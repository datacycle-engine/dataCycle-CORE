# frozen_string_literal: true

# [#45442] Auto-geocoding records the coordinates it set in the auto_geocoding property, which core
# adds to every template that opts in, instead of the Geocoding > geocoded concept in
# universal_classifications, which imports replace and the editor form re-submits. Moves the
# concept's links of those templates' contents over; on any other template, e.g. one that
# GeocodeFunctions tags, they stay.
#
# Raises when an opted-in template lacks the property, i.e. the templates were not imported first,
# as a recorded migration never runs again.
class MoveAutoGeocodingOwnershipIntoItsProperty < ActiveRecord::Migration[8.1]
  def up
    property = DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY
    templates = DataCycleCore::ThingTemplate.all.to_a
    unimported = templates.select { |template| DataCycleCore::MasterData::Templates::Extensions::AutoGeocode.ownership_template?(template.schema.with_indifferent_access) && template.property_names.exclude?(property) }
    raise "#{unimported.map(&:template_name).join(', ')} lack #{property} - import the templates first (dc:update:configs)" if unimported.present?

    geocoded_ids = DataCycleCore::Feature::AutoGeocode.geocoded_classification_ids
    return say('no Geocoding > geocoded concept, nothing to move') if geocoded_ids.blank?

    template_names = templates.select { |template| template.property_names.include?(property) }.map(&:template_name)
    moved = DataCycleCore::ConceptContent
      .where(relation: 'universal_classifications', concept_id: geocoded_ids)
      .where(content_data_id: DataCycleCore::Thing.where(template_name: template_names).select(:id))
      .update_all(relation: property)

    say "moved #{moved} Geocoding > geocoded link(s) into #{property}"
  end

  def down
  end
end
