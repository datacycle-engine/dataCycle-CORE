# frozen_string_literal: true

# [#52971] Merges the schemes an external system holds twice under one name, one of them keyless,
# then gives every keyless scheme of an external system its name as key.
#
# The keyless schemes come from the dC-Sync, their copies and keyed twins from imports that looked
# them up by key. A group with two keyed schemes holds no copies and stays as it is.
class MergeKeylessConceptSchemeDuplicates < ActiveRecord::Migration[8.1]
  def up
    duplicate_groups.each { |concept_schemes| merge(concept_schemes) }
    set_missing_external_keys
  end

  # Deliberately empty: merged schemes and moved concepts cannot be told apart afterwards.
  def down
  end

  private

  # Locked: jobs run during data migrations, and a concept an import writes into a scheme about to
  # be destroyed would go with it.
  def duplicate_groups
    DataCycleCore::ConceptScheme
      .where.not(external_system_id: nil)
      .group(:external_system_id, :name)
      .having('COUNT(*) > 1 AND COUNT(external_key) < COUNT(*)')
      .pluck(:external_system_id, :name)
      .map { |external_system_id, name| DataCycleCore::ConceptScheme.where(external_system_id:, name:).lock.to_a }
  end

  def merge(concept_schemes)
    label = "#{concept_schemes.first.name} (#{concept_schemes.first.external_system_id})"
    keyed = concept_schemes.select { |cs| cs.external_key.present? }
    return say("#{label}: skipped, #{keyed.size} schemes carry a key") if keyed.many?

    survivor = survivor(concept_schemes)
    (concept_schemes - [survivor]).each do |concept_scheme|
      moved = move_concepts(concept_scheme, survivor)
      repoint_references(concept_scheme, survivor)
      concept_scheme.reload.destroy!
      say("#{label}: merged #{concept_scheme.id} into #{survivor.id}, #{moved} concepts moved")
    end

    # only now: the key is free once its scheme is gone
    survivor.update_columns(external_key: keyed.first.external_key) if survivor.external_key.blank? && keyed.any?
  end

  # The scheme reaching the most contents, so that the fewest contents see their concepts move.
  def survivor(concept_schemes)
    ids = concept_schemes.map(&:id)
    contents = DataCycleCore::CollectedConceptContent.where(concept_scheme_id: ids).group(:concept_scheme_id).distinct.count(:thing_id)
    concepts = DataCycleCore::Concept.reorder(nil).where(concept_scheme_id: ids).group(:concept_scheme_id).count

    concept_schemes.min_by do |cs|
      [-contents.fetch(cs.id, 0), -concepts.fetch(cs.id, 0), cs.external_key.present? ? 0 : 1, cs.created_at]
    end
  end

  # One UPDATE and concepts_changed, the way BulkImport moves concepts into a scheme. The
  # scheme-change triggers (#52535) regenerate the collected_concept_contents of the moved concepts.
  # A row still naming +from+ for a concept in another scheme is left only by an interrupted
  # DestroyOrphanedConcepts rebuild; repointed here, it is not taken along by the destroy's foreign key.
  def move_concepts(from, to)
    DataCycleCore::CollectedConceptContent.where(concept_scheme_id: from.id).update_all(concept_scheme_id: to.id)
    ids = DataCycleCore::Concept.where(concept_scheme_id: from.id).ids
    return 0 if ids.empty?

    DataCycleCore::Concept.where(id: ids).update_all(concept_scheme_id: to.id, updated_at: Time.zone.now)
    to.concepts_changed(changed: [], renamed: [], moved: ids)
    ids.size
  end

  # Repointed rather than left to ConceptScheme#clean_stored_filters, which would drop the id and so
  # widen a filter on only this scheme to all contents.
  def repoint_references(from, to)
    DataCycleCore::Collection.where('parameters::TEXT LIKE ?', "%#{from.id}%").find_each do |collection|
      collection.parameters = JSON.parse(collection.parameters.to_json.gsub(from.id, to.id))
      collection.save!(validate: false)
    end

    DataCycleCore::CollectionConceptSchemeLink.where(concept_scheme_id: from.id).find_each do |link|
      DataCycleCore::CollectionConceptSchemeLink.find_or_create_by!(collection_id: link.collection_id, concept_scheme_id: to.id)
    end
  end

  def set_missing_external_keys
    updated = exec_update(<<~SQL.squish)
      UPDATE concept_schemes
      SET external_key = candidates.name
      FROM (
          SELECT DISTINCT ON (cs.external_system_id, cs.name) cs.id,
            cs.name
          FROM concept_schemes cs
          WHERE cs.external_system_id IS NOT NULL
            AND cs.external_key IS NULL
            AND NOT EXISTS (
              SELECT 1
              FROM concept_schemes other
              WHERE other.external_system_id = cs.external_system_id
                AND other.external_key = cs.name
            )
          ORDER BY cs.external_system_id, cs.name, cs.created_at, cs.id
        ) candidates
      WHERE concept_schemes.id = candidates.id
    SQL
    say("#{updated} schemes got their name as external_key")

    remaining = DataCycleCore::ConceptScheme.where.not(external_system_id: nil).where(external_key: nil).pluck(:name)
    say("still without external_key: #{remaining.join(' | ')}") if remaining.present?
  end
end
