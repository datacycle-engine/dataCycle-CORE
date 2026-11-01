# frozen_string_literal: true

module DataCycleCore
  module Content
    module Extensions
      module TemplateConversion
        # The feasibility checks behind TemplateConversion#template_conversion_errors, run before a
        # conversion changes anything. Mixed into TemplateConversion.
        module Feasibility
          private

          # Incoming links must remain valid in the target template. The relation is owned by the other
          # side and is NOT removed on conversion, so the target must still satisfy the type the relation
          # requires - whether expressed as an explicit template_name or as a classification stored_filter
          # (e.g. Inhaltstypen/Ort, a subtree that contains both POI and Lift but not Organisation).
          def invalid_incoming_relation_errors(target_template)
            return [] unless persisted?

            target_type_names = content_type_names(target_template)

            content_content_b.includes(:content_a).filter_map do |cc|
              parent = cc.content_a
              next if parent.nil?

              definition = parent.property_definitions[cc.relation_a]
              next if definition.blank? || incoming_relation_accepts_target?(definition, target_template, target_type_names)

              "incoming relation '#{cc.relation_a}' from '#{parent.template_name}' (#{parent.id}) does not allow target template '#{target_template.template_name}'"
            end
          end

          # Whether the target template is still an allowed target for an incoming relation. It must
          # satisfy *both* the relation's explicit template_name constraint and its classification
          # stored_filter constraint(s) when present.
          def incoming_relation_accepts_target?(definition, target_template, target_type_names)
            template_name_allows?(definition, target_template.template_name) &&
              classification_filters_satisfied?(definition, target_type_names)
          end

          # Outgoing links that survive the conversion (preserved global/local relations) must be valid
          # in the target template - each related content must satisfy the target relation's template_name
          # and classification stored_filter constraint(s).
          #
          # loads related contents directly (without applying the property's own stored_filter),
          # so the check can actually see contents that fall outside it.
          # an empty preserved relation carries no data, so a target that does not define it (or whose
          # constraints it would violate) cannot orphan anything - it must not block the conversion (#43079).
          def invalid_outgoing_relation_errors(target_template)
            return [] unless persisted?

            target_content = DataCycleCore::Thing.new(template_name: target_template.template_name)
            preserved_relation_names = preserved_property_names & (linked_property_names + embedded_property_names)

            preserved_relation_names.flat_map do |relation|
              related_contents = content_content_a.where(relation_a: relation).includes(:content_b).filter_map(&:content_b)
              next [] if related_contents.empty?

              definition = target_content.property_definitions[relation]
              next ["preserved relation '#{relation}' is not defined in target template '#{target_template.template_name}'"] if definition.blank?

              related_contents.filter_map do |related|
                next if template_name_allows?(definition, related.template_name) &&
                        outgoing_classification_filters_satisfied?(definition, content_type_names(related.thing_template))

                "outgoing relation '#{relation}' links '#{related.template_name}' (#{related.id}) which is not allowed in target template '#{target_template.template_name}'"
              end
            end
          end

          # Required attributes in the target template must be fillable via the import data or kept through the conversion.
          def unfillable_required_property_errors(target_template, data)
            target_content = DataCycleCore::Thing.new(template_name: target_template.template_name)
            surviving = property_names - obsolete_property_names_for(target_template)

            target_content.required_property_names.filter_map do |property|
              next if DataCycleCore::DataHashService.present?(data[property])
              next if target_content.default_value_property_names.include?(property)
              # value is not removed by the conversion and is already present on the content
              next if surviving.include?(property) && persisted? && DataCycleCore::DataHashService.present?(try(property))

              "required property '#{property}' of target template '#{target_template.template_name}' cannot be filled"
            end
          end

          def template_name_allows?(definition, template_name)
            allowed = Array.wrap(definition&.dig('template_name')).map(&:to_s)
            allowed.blank? || allowed.include?(template_name)
          end

          # Whether the candidate content-type names satisfy every classification stored_filter constraint
          # of the definition. The A→B implication ("if the source satisfies it, the candidate must too")
          # is correct for INCOMING relation checks: a constraint the source already satisfies must remain
          # satisfied after the conversion. Constraints on other classification trees never match a
          # content-type name, so !source_match short-circuits them without causing a false rejection.
          # Use outgoing_classification_filters_satisfied? for OUTGOING relation checks.
          def classification_filters_satisfied?(definition, candidate_type_names)
            source_type_names = content_type_names(thing_template)

            stored_filter_classification_constraints(definition).all? do |constraint|
              !classification_names_match?(source_type_names, constraint) ||
                classification_names_match?(candidate_type_names, constraint)
            end
          end

          # For outgoing relations the constraint applies directly to the related content — the converting
          # content's own classification is irrelevant. Stored_filter constraints on linked relations are
          # always about Inhaltstypen (content-type classification), so content_type_names gives sufficient
          # signal regardless of the converting content's own type.
          def outgoing_classification_filters_satisfied?(definition, candidate_type_names)
            stored_filter_classification_constraints(definition).all? do |constraint|
              classification_names_match?(candidate_type_names, constraint)
            end
          end

          # classification constraints (tree + aliases) from a relation's stored_filter, e.g.
          # Event#content_location -> { tree_label: 'Inhaltstypen', aliases: ['Ort'] }
          def stored_filter_classification_constraints(definition)
            Array.wrap(definition['stored_filter']).filter_map do |filter|
              config = filter['with_classification_aliases_and_treename']
              next if config.blank? || config['treeLabel'].blank? || config['aliases'].blank?

              { tree_label: config['treeLabel'], aliases: Array.wrap(config['aliases']) }
            end
          end

          def classification_names_match?(names, constraint)
            satisfying = DataCycleCore::Concept
              .for_tree(constraint[:tree_label])
              .with_internal_name(constraint[:aliases])
              .with_descendants
              .pluck(:internal_name)
            names.intersect?(satisfying)
          end

          # the content-type classification names a content of the given template would carry
          # (its data_type default, e.g. POI/Lift/Organisation, plus the template name as a fallback)
          def content_type_names(template)
            value = template&.schema&.dig('properties', 'data_type', 'default_value')
            [template&.template_name, value.is_a?(Hash) ? value['value'] : value].compact
          end
        end
      end
    end
  end
end
