# frozen_string_literal: true

module DataCycleCore
  # The drag and drop of the classification administration: moving a concept and merging one into
  # another, the two actions that re-parent concepts. A refusal answers 200 with an error payload,
  # which the drag-and-drop JS shows as a callout before it puts the dragged concept back.
  module ConceptTreeChangeActions
    extend ActiveSupport::Concern

    # Moves a concept behind a sibling, or first below a new parent, in its own tree or another one.
    def move
      concept_scheme = DataCycleCore::ConceptScheme.find(move_params[:concept_scheme_id])

      authorize! :edit, concept_scheme

      raise ActiveRecord::RecordNotFound if move_params[:concept_id].blank?

      concepts = DataCycleCore::Concept.where(id: move_params.values_at(:concept_id, :previous_concept_id, :new_parent_concept_id).compact).index_by(&:id)

      waiting_at_most_a_minute do
        concepts[move_params[:concept_id]].move_after(
          concept_scheme,
          move_params[:previous_concept_id]&.then { |id| concepts[id] },
          move_params[:new_parent_concept_id]&.then { |id| concepts[id] }
        )
      end

      flash.now[:success] = I18n.t('classification_administration.move.success', locale: helpers.active_ui_locale)

      render json: flash.discard.to_h
    rescue DataCycleCore::Error::ConceptCycleError
      render json: { error: I18n.t('classification_administration.move.cycle', locale: helpers.active_ui_locale) }
    rescue ActiveRecord::LockWaitTimeout
      render json: { error: I18n.t('classification_administration.move.busy', locale: helpers.active_ui_locale) }
    end

    # Folds the source concept into the target, which takes over its children.
    def merge
      concepts = DataCycleCore::Concept.where(id: merge_params.values_at(:source_concept_id, :target_concept_id).compact).index_by(&:id)
      source_concept = concepts[merge_params[:source_concept_id]]
      target_concept = concepts[merge_params[:target_concept_id]]

      raise ActiveRecord::RecordNotFound if source_concept.nil? || target_concept.nil?

      authorize! :edit, source_concept
      authorize! :edit, target_concept

      waiting_at_most_a_minute { source_concept.merge_with_children(target_concept) }

      flash.now[:success] = I18n.t('classification_administration.merge.success', locale: helpers.active_ui_locale)

      render json: flash.discard.to_h
    rescue DataCycleCore::Error::AmbiguousConceptExternalSystemError
      render json: { error: I18n.t('classification_administration.merge.ambiguous_external_system', locale: helpers.active_ui_locale) }
    rescue DataCycleCore::Error::ConceptCycleError
      render json: { error: I18n.t('classification_administration.merge.cycle', locale: helpers.active_ui_locale) }
    rescue ActiveRecord::LockWaitTimeout
      render json: { error: I18n.t('classification_administration.merge.busy', locale: helpers.active_ui_locale) }
    end

    private

    # Every lock the block waits for gives up after a minute with ActiveRecord::LockWaitTimeout -
    # above all Concept.one_tree_change_at_a_time's, which a bulk import holds for its whole
    # statement and which every other caller waits for without a limit. A reorder below the same
    # parent takes no tree lock, though its order update can still wait for the rows a bulk import
    # of the same scheme holds.
    def waiting_at_most_a_minute
      ActiveRecord::Base.transaction do
        ActiveRecord::Base.connection.exec_query("SET LOCAL lock_timeout = '1min';")
        yield
      end
    end

    def move_params
      params.transform_keys(&:underscore).permit(:concept_id, :concept_scheme_id, :previous_concept_id, :new_parent_concept_id)
    end

    def merge_params
      params.transform_keys(&:underscore).permit(:source_concept_id, :target_concept_id)
    end
  end
end
