# frozen_string_literal: true

module DataCycleCore
  module Content
    module Extensions
      # In-place type conversion of a content during import (e.g. POI -> Lift),
      # built on top of the STI casting in TemplateModels:
      #
      #   * can_become?(target)                - feasibility check
      #   * update_template!(target_template:) - perform the in-place conversion (gated + persisting)
      #   * preserved_property_names           - global + local attributes kept across any conversion
      #   * obsolete_property_names_for        - which attributes a conversion would drop
      #   * an after_update callback that removes obsolete attributes whenever template_name changed
      #
      # "in-place" refers to the RECORD: the same database row / GUID is kept (an UPDATE, not a
      # delete-and-reinsert), so no new record is created. It does NOT mean the same Ruby object - under
      # STI a loaded object's class cannot change, so update_template! returns a NEW instance re-cast to
      # the target template's subclass (via TemplateModels#becomes!); the original receiver is left as the
      # old subclass. Global/local attributes and anything the new template still defines are preserved
      # (the import re-maps the latter).
      #
      # Depends on TemplateModels (becomes!, template_name=/thing_template=, update_template_properties);
      # include TemplateModels first, then this concern.
      #
      # Feasibility rules:
      #   * Incoming links must remain valid in the target template (template_name + stored_filter constraints)
      #   * Preserved (global/local) outgoing links must be valid in the target template
      #   * All required target attributes must be fillable via import data, defaults, or surviving values
      module TemplateConversion
        extend ActiveSupport::Concern

        include Feasibility
        include PostConversionValidation

        included do
          after_update :cleanup_after_template_conversion, if: :template_name_previously_changed?
        end

        # Whether this content may be converted to the target template: are all existing relations valid
        # in the target type and all required target attributes fillable? (target: name or ThingTemplate)
        def can_become?(target, data: {})
          template_conversion_errors(target, data:).empty?
        end

        # The feasibility errors for converting to the target template (empty == can_become?).
        def template_conversion_errors(target, data: {})
          resolved_target = resolved_template_for(target)
          return ["target template not found: #{target}"] if resolved_target.nil?
          # embedded children are created/updated/destroyed by their embedding parent (no own import item,
          # external_key or history), so an in-place conversion here would be orphaned on the next parent
          # import - refuse it rather than corrupt the parent's embedded data.
          return ["embedded content '#{template_name}' cannot be converted: embedded children are managed by their parent and have no independent import path"] if embedded?

          invalid_incoming_relation_errors(resolved_target) +
            invalid_outgoing_relation_errors(resolved_target) +
            unfillable_required_property_errors(resolved_target, data.with_indifferent_access)
        end

        # Performs the in-place (same row/GUID) conversion and returns the converted record.
        #
        # This is the import-facing, GATED + PERSISTING wrapper around the becomes! cast primitive: it
        # checks feasibility (raising unless can_become?), then - in its own transaction - becomes! ->
        # save! (which fires the after_update cleanup that drops obsolete data) -> materializes the new
        # content-type classifications -> re-validates incoming and outgoing relations against the REAL
        # StoredFilter, now that the record actually carries the target type. Any failure rolls the conversion
        # back. Distinct from becomes!, the bare ungated unsaved cast - do not fold the gate/save into it.
        #
        # "in-place" is about the record (same row, same GUID, UPDATE not INSERT). The RETURNED object
        # is a NEW instance re-cast to the target subclass (the receiver's Ruby class cannot change under
        # STI), so it can be reloaded / queried without an STI SubclassNotFound; the receiver is stale.
        #
        # @raise [TemplateConversionError] if the conversion is infeasible or fails post-conversion
        #   validation - refuses to convert (rolling back) rather than corrupt data.
        def update_template!(target_template:, data: {})
          errors = template_conversion_errors(target_template, data:)
          raise build_template_conversion_error(target_template, errors) if errors.present?

          resolved_target = resolved_template_for(target_template)
          became = nil
          source_template_name = template_name
          source_external_source = external_source

          ActiveRecord::Base.transaction(requires_new: true) do
            became = becomes!(resolved_target.template_name)
            became.save!

            post_errors = became.send(:post_conversion_errors)
            raise build_template_conversion_error(target_template, post_errors, template_name: source_template_name, external_source: source_external_source) if post_errors.present?
          end

          became
        end

        # Property names preserved across any conversion (global + local attributes).
        def preserved_property_names
          (global_property_names + local_property_names).uniq
        end

        # Property names whose stored data is removed when converting to target_template: everything
        # except global/local (and internal) attributes is dropped, so the target's attributes are
        # re-mapped cleanly by the import. Required source attributes that the target still defines are
        # kept (re-mapped in place, avoiding a transient invalid/empty state and multi-locale loss). The
        # life-cycle stage (e.g. data_pool) is kept too, since imports rarely deliver it (#52674). A
        # life_cycle flag on either template keeps it: a dropped stage would come back as the target's
        # default, so the conversion would reactivate an archived content.
        def obsolete_property_names_for(target_template)
          target = resolved_template_for(target_template)
          target_content = DataCycleCore::Thing.new(template_name: target.template_name) if target
          life_cycle_names = [self, target_content].flat_map { |content| DataCycleCore::Feature::LifeCycle.allowed_attribute_keys(content) }
          kept_property_names = required_property_names + life_cycle_names

          writable_property_names -
            global_property_names -
            local_property_names -
            internal_property_names -
            (kept_property_names & Array.wrap(target&.property_names))
        end

        private

        # Resolves a conversion target to its ThingTemplate, accepting whatever shape the caller holds:
        #
        # - a ThingTemplate (returned as-is),
        # - a content/template Thing (the importer supplies Thing.new(template_name:) via load_template), or
        # - a template name as a String/Symbol.
        #
        # Returns nil when no such template exists (callers surface that as a feasibility error).
        def resolved_template_for(target)
          return target if target.is_a?(DataCycleCore::ThingTemplate)

          template_name = target.respond_to?(:template_name) ? target.template_name : target&.to_s
          DataCycleCore::ThingTemplate.find_by(template_name:)
        end

        def build_template_conversion_error(target_template, validation_errors, template_name: self.template_name, external_source: self.external_source)
          expected_template_name = target_template.respond_to?(:template_name) ? target_template.template_name : target_template&.to_s

          DataCycleCore::Error::Import::TemplateConversionError.new(
            template_name:,
            expected_template_name:,
            external_source:,
            external_key: external_key,
            validation_errors:
          )
        end

        # Removes obsolete attribute data after the template conversion (e.g. POI -> Lift), keeping the GUID,
        # global/local attributes, and anything the new template still defines. Uses the previous template's
        # definitions (the record is already on the new template here) and direct deletion, because
        # set_data_hash would slice obsolete attributes against the new template's schema.
        def cleanup_after_template_conversion
          return if history?

          previous_template_name = template_name_previously_was
          return if previous_template_name.blank?

          previous = DataCycleCore::Thing.new(template_name: previous_template_name)
          return if previous.template_missing?

          obsolete = previous.obsolete_property_names_for(thing_template)
          remove_obsolete_template_attribute_data(obsolete, previous) if obsolete.present?
        end

        def remove_obsolete_template_attribute_data(names, previous)
          obsolete_value_keys = []
          obsolete_translated_keys = []

          names.each do |name|
            if previous.linked_property_names.include?(name)
              content_content_a.where(relation_a: name).delete_all
            elsif previous.embedded_property_names.include?(name)
              destroy_embedded_children(name)
            elsif previous.classification_property_names.include?(name)
              concept_contents.where(relation: name).delete_all
            elsif previous.asset_property_names.include?(name)
              asset_contents.where(relation: name).destroy_all
            elsif previous.schedule_property_names.include?(name)
              DataCycleCore::Schedule.where(thing_id: id, relation: name).destroy_all
            elsif previous.timeseries_property_names.include?(name)
              DataCycleCore::Timeseries.where(thing_id: id, property: name).delete_all
            elsif previous.collection_property_names.include?(name)
              content_collection_links.where(relation: name).delete_all
            elsif previous.geo_property_names.include?(name)
              geometries.where(relation: name).destroy_all
            elsif previous.property_definitions.dig(name, 'storage_location') == 'translated_value'
              obsolete_translated_keys << name
            else
              obsolete_value_keys << name
            end
          end

          remove_obsolete_jsonb_data(obsolete_value_keys, obsolete_translated_keys)
        end

        def destroy_embedded_children(name)
          child_ids = content_content_a.where(relation_a: name).pluck(:content_b_id)
          content_content_a.where(relation_a: name).delete_all
          DataCycleCore::Thing.where(id: child_ids).find_each(&:destroy)
        end

        # value attributes live in the metadata jsonb column; translated_value attributes live in the
        # content jsonb of every translation (so obsolete translated values are cleared for all locales).
        # update_column is used to avoid re-triggering save callbacks from within after_update.
        def remove_obsolete_jsonb_data(value_keys, translated_keys)
          update_column(:metadata, (self[:metadata] || {}).except(*value_keys)) if value_keys.present?

          return if translated_keys.blank?

          translations.each do |translation|
            translation.update_column(:content, (translation.read_attribute(:content) || {}).except(*translated_keys))
          end
        end
      end
    end
  end
end
