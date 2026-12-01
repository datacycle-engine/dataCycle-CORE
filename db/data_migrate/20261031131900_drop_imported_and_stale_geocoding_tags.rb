# frozen_string_literal: true

# [#45442] Geocoding > geocoded marks the coordinates this instance auto-geocoded. Drops the links that
# do not: every Geocoding link of a content a dc-sync system imported, as the tree no longer travels
# with dc-sync and another instance's tag says nothing about this one; and the ownership links
# MoveAutoGeocodingOwnershipIntoItsProperty recorded although the feature did not set the coordinates
# the content carries now - links older than the feature, of a content without coordinates, or of
# coordinates more precise than any geocoder answers, i.e. replaced by a source while the feature was
# off. Deletes the links directly, so it invalidates the cached API output itself.
#
# Two cases fall through: a pin an editor moved keeps its link, as the editor rounds to the same 5
# decimals as the geocoder (see Feature::AutoGeocode.backfill on re-validating), and a link older than
# the feature goes even where the feature later re-derived the coordinates, as it reused that link -
# those coordinates then count as authoritative.
class DropImportedAndStaleGeocodingTags < ActiveRecord::Migration[8.1]
  DC_SYNC_STRATEGY = 'Datacycle::Connector::DcSync::Import'
  # the release of auto-geocoding (87a4b856a8): no ownership link from before it is the feature's own
  FEATURE_RELEASED_ON = Date.new(2026, 6, 29)
  # every provider of datacycle-feature-geocode rounds the points it answers to this many decimals
  GEOCODER_DECIMALS = 5

  def up
    concept_ids = DataCycleCore::Concept.for_tree(DataCycleCore::Feature::AutoGeocode::GEOCODING_TREE).pluck(:id)
    return say('no Geocoding tree, nothing to drop') if concept_ids.blank?

    imported = imported_links(concept_ids)
    stale = stale_ownership_links
    thing_ids = (imported.pluck(:content_data_id) + stale.pluck(:content_data_id)).uniq

    dropped_imported = imported.delete_all
    dropped_stale = stale.delete_all
    DataCycleCore::Thing.where(id: thing_ids).with_cached_related_contents.invalidate_all if thing_ids.present?

    say "dropped #{dropped_imported} Geocoding link(s) dc-sync imported and #{dropped_stale} stale ownership link(s) of #{thing_ids.size} content(s)"
  end

  def down
  end

  private

  def imported_links(concept_ids)
    DataCycleCore::ConceptContent
      .where(concept_id: concept_ids)
      .where(content_data_id: DataCycleCore::Thing.where(external_source_id: dc_sync_system_ids).select(:id))
  end

  def dc_sync_system_ids
    DataCycleCore::ExternalSystem.all.select { |external_system|
      Array.wrap(external_system.import_config&.values).any? { |step| step.try(:[], :import_strategy) == DC_SYNC_STRATEGY }
    }.map(&:id)
  end

  # Without a geo target the feature cannot have set any coordinates, so every ownership link is stale.
  def stale_ownership_links
    links = DataCycleCore::ConceptContent.where(
      relation: DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY,
      concept_id: DataCycleCore::Feature::AutoGeocode.geocoded_classification_ids
    )
    target = DataCycleCore::Feature::AutoGeocode.target_key
    return links if target.blank?

    links.where(created_at: ...FEATURE_RELEASED_ON).or(links.where(<<~SQL.squish, target:, decimals: GEOCODER_DECIMALS))
      NOT EXISTS (
        SELECT 1 FROM geometries
        WHERE geometries.thing_id = concept_contents.content_data_id
          AND geometries.relation = :target
          AND ROUND(ST_X(geometries.geom)::numeric, :decimals) = ST_X(geometries.geom)::numeric
          AND ROUND(ST_Y(geometries.geom)::numeric, :decimals) = ST_Y(geometries.geom)::numeric
      )
    SQL
  end
end
