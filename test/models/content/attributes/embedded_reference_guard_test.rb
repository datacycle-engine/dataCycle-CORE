# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Content
    module Attributes
      # An embedded slot writes what the content already embeds and takes up another id only where
      # that reaches no other content's data (Content::EmbeddedReferenceGuard). Without the guard a
      # save on one content wrote over an arbitrary content named by id inside an embedded item,
      # linked it, and the next save dropping it destroyed it -- reachable by a user with :update on
      # the parent alone (Redmine #52726).
      class EmbeddedReferenceGuardTest < DataCycleCore::TestCases::ActiveSupportTestCase
        def tester
          DataCycleCore::User.find_by(email: 'tester@datacycle.at')
        end

        # two contents of one external system, the first holding a block of that system
        def imported_contents_sharing_a_link
          external_source_id = DataCycleCore::ExternalSystem.first.id
          first = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'first imported', potential_action: [{ name: 'menu' }] })
          second = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'second imported' })
          block = first.potential_action.first
          [first, second, block].each { |content| content.update_column(:external_source_id, external_source_id) }

          [block, first, second]
        end

        # a content Computed-Embedded-Copy copies embedded_value from, holding one block
        def computed_source_with_block(name)
          source = DataCycleCore::TestPreparations.create_content(
            template_name: 'Computed-Common-attribute_value_from_first_existing_linked',
            data_hash: { name:, embedded_value: [{ name: "#{name} block" }] }
          )

          [source, source.embedded_value.first]
        end

        # A single-template slot (potential_action -> Action), the shape the finding was found on: a
        # payload item needs no template_name, so validation passes and the guard is what refuses.
        test 'an id with attributes may not write over a content a single-template slot does not embed' do
          victim = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'untouched' })
          parent = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'attacker' })

          assert_raises(DataCycleCore::Error::Api::BadRequestError) do
            parent.set_data_hash(data_hash: { potential_action: [{ id: victim.id, name: 'pwned' }] }, current_user: tester)
          end

          victim.reload

          assert_equal 'untouched', victim.name
          assert_nil victim.external_source_id
          assert_predicate victim.content_content_b, :empty?, 'victim must not be linked into the attacker'
          assert_empty parent.reload.potential_action
        end

        # The same for a multi-template slot: template_name resolves the template so validation
        # passes, and the guard refuses the foreign id the attributes would have overwritten.
        test 'an id with attributes may not write over another content embedded block' do
          owner = DataCycleCore::TestPreparations.create_content(
            template_name: 'Embedded-Multiple-Templates-Entity-1',
            data_hash: { name: 'owner', embedded_creative_work: [{ name: 'own block', template_name: 'Embedded-Multiple-Templates-1' }] }
          )
          block = owner.embedded_creative_work.first
          attacker = DataCycleCore::TestPreparations.create_content(
            template_name: 'Embedded-Multiple-Templates-Entity-1',
            data_hash: { name: 'attacker' }
          )

          assert_raises(DataCycleCore::Error::Api::BadRequestError) do
            attacker.set_data_hash(
              data_hash: { embedded_creative_work: [{ id: block.id, template_name: 'Embedded-Multiple-Templates-1', name: 'pwned' }] },
              current_user: tester
            )
          end

          assert_equal 'own block', block.reload.name
          assert_empty attacker.reload.embedded_creative_work
        end

        test 'a content writes the embedded block it already holds' do
          parent = DataCycleCore::TestPreparations.create_content(
            template_name: 'Embedded-Multiple-Templates-Entity-1',
            data_hash: { name: 'parent', embedded_creative_work: [{ name: 'own block', template_name: 'Embedded-Multiple-Templates-1' }] }
          )
          block = parent.embedded_creative_work.first

          parent.set_data_hash(
            data_hash: { embedded_creative_work: [{ id: block.id, template_name: 'Embedded-Multiple-Templates-1', name: 'renamed block' }] },
            current_user: tester
          )

          assert_equal [block.id], parent.reload.embedded_creative_work.pluck(:id)
          assert_equal 'renamed block', block.reload.name
        end

        # A bare link is no less a takeover than a write: the block linked is this content's own on
        # the next save, which may then write it while the other content still shows it.
        test 'a bare id may not take up a block another content embeds' do
          victim = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'bare victim', potential_action: [{ name: 'victim action' }] })
          block = victim.potential_action.first
          parent = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'bare attacker' })

          assert_raises(DataCycleCore::Error::Api::BadRequestError) do
            parent.set_data_hash(data_hash: { potential_action: [{ id: block.id }] }, current_user: tester)
          end

          assert_empty parent.reload.potential_action
          assert_equal [victim.id], block.content_a.pluck(:id)
        end

        # TestEmbeddedPlaceData's slot accepts the entity template testPlace, so validation lets the
        # bare id of a testPlace through and the guard alone refuses it. Linked, the entity would be
        # destroyed by the next save dropping it: only embedded content survives that while another
        # content holds it (DestroyContent#destroy_thing?).
        test 'an entity named by its bare id is refused and survives the next save' do
          place = DataCycleCore::TestPreparations.create_content(template_name: 'testPlace', data_hash: { name: 'bare entity' })
          parent = DataCycleCore::TestPreparations.create_content(template_name: 'TestEmbeddedPlaceData', data_hash: { name: 'bare entity attacker' })

          assert_raises(DataCycleCore::Error::Api::BadRequestError) do
            parent.set_data_hash(data_hash: { test_place: [{ id: place.id }] }, current_user: tester)
          end

          parent.set_data_hash(data_hash: { name: 'bare entity attacker', test_place: [] }, current_user: tester)

          assert DataCycleCore::Thing.exists?(place.id)
          assert_empty parent.reload.test_place
        end

        # A multi-template reference carries template_name besides the id, which is enough for
        # set_embedded to write the block: it reset the block's external_source_id to this content's.
        test 'a multi-template reference may not take up a block another content embeds' do
          external_source_id = DataCycleCore::ExternalSystem.first.id
          owner = DataCycleCore::TestPreparations.create_content(
            template_name: 'Embedded-Multiple-Templates-Entity-1',
            data_hash: { name: 'reference owner', embedded_creative_work: [{ name: 'owner block', template_name: 'Embedded-Multiple-Templates-1' }] }
          )
          block = owner.embedded_creative_work.first
          block.update_column(:external_source_id, external_source_id)
          attacker = DataCycleCore::TestPreparations.create_content(template_name: 'Embedded-Multiple-Templates-Entity-1', data_hash: { name: 'reference attacker' })

          assert_raises(DataCycleCore::Error::Api::BadRequestError) do
            attacker.set_data_hash(data_hash: { embedded_creative_work: [{ id: block.id, template_name: 'Embedded-Multiple-Templates-1' }] }, current_user: tester)
          end

          assert_equal external_source_id, block.reload.external_source_id
        end

        # A block no content holds reaches nobody's data -- the APIv4 push creates one right before
        # it links it.
        test 'a block no other content holds may be taken up with its fields' do
          holder = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'orphan holder', potential_action: [{ name: 'orphan action' }] })
          block = holder.potential_action.first
          DataCycleCore::ContentContent.where(content_b_id: block.id).delete_all
          parent = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'orphan adopter' })

          parent.set_data_hash(data_hash: { potential_action: [{ id: block.id, name: 'adopted action' }] }, current_user: tester)

          assert_equal [block.id], parent.reload.potential_action.pluck(:id)
          assert_equal 'adopted action', block.reload.name
        end

        # A version restore hands back the blocks of that version under their old ids. A block
        # replaced or removed since no longer exists, so its id names no content and the save
        # creates the block under it again.
        test 'restoring a version recreates a block replaced since' do
          content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'restore replaced', potential_action: [{ name: 'action 1' }] })
          old_block_id = content.potential_action.first.id
          content.set_data_hash(data_hash: { potential_action: [{ name: 'action 2' }] }, current_user: tester)

          assert content.histories.first.restore_version(current_user: tester)
          action = content.reload.potential_action.first

          assert_equal [old_block_id, 'action 1'], [action.id, action.name]
        end

        test 'restoring a version recreates a block removed since' do
          content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'restore removed', potential_action: [{ name: 'action 1' }] })
          content.set_data_hash(data_hash: { potential_action: [] }, current_user: tester)

          assert content.histories.first.restore_version(current_user: tester)
          assert_equal ['action 1'], content.reload.potential_action.map(&:name)
        end

        # A restore leaves a computed embedded attribute to its compute, which links the blocks of the
        # source the restored version copies from: handed back, the links of the version would name a
        # block another content holds.
        test 'restoring a version relinks the blocks of the source it copied from' do
          first_source, first_block = computed_source_with_block('first restored source')
          second_source, = computed_source_with_block('second restored source')
          copy = DataCycleCore::TestPreparations.create_content(template_name: 'Computed-Embedded-Copy', data_hash: { name: 'restored copy', copied_from: [first_source.id] })
          copy.set_data_hash(data_hash: { copied_from: [second_source.id] }, current_user: tester)

          assert copy.histories.first.restore_version(current_user: tester)
          assert_equal [first_block.id], copy.reload.embedded_value.pluck(:id)
        end

        # The fields the source's block had in the version are the source's to keep.
        test 'restoring a version leaves the fields of a block its compute linked to the source' do
          source, block = computed_source_with_block('restored source')
          copy = DataCycleCore::TestPreparations.create_content(template_name: 'Computed-Embedded-Copy', data_hash: { name: 'restored copy', copied_from: [source.id] })
          copy.set_data_hash(data_hash: { name: 'restored copy renamed' }, current_user: tester)
          source.set_data_hash(data_hash: { embedded_value: [{ id: block.id, name: 'renamed by the source' }] }, current_user: tester)

          assert copy.histories.first.restore_version(current_user: tester)
          assert_equal 'renamed by the source', block.reload.name
        end

        # An import shares a block across the contents of its system -- Timm4 keys a download action
        # by its link alone, so a second restaurant offering the same menu gets the first one's
        # block, fields included. Written as that system, the save may take it up.
        test 'an import may take up a block its system holds for another content' do
          block, first, second = imported_contents_sharing_a_link
          second.webhook_source = DataCycleCore::ExternalSystem.first.name

          second.set_data_hash(data_hash: { potential_action: [{ id: block.id, name: 'menu' }] })

          assert_equal [first.id, second.id].sort, block.content_a.pluck(:id).sort
        end

        test 'an editor may not write a block an import holds for another content' do
          block, _first, second = imported_contents_sharing_a_link

          assert_raises(DataCycleCore::Error::Api::BadRequestError) do
            second.set_data_hash(data_hash: { potential_action: [{ id: block.id, name: 'pwned' }] }, current_user: tester)
          end

          assert_equal 'menu', block.reload.name
        end

        # The compute of an aggregate attribute hands back the bare ids of the aggregated content's
        # blocks, which links them a second time; no editor form, push or MCP call carries a
        # computed attribute.
        test 'a computed attribute links the blocks of the content it copies from' do
          source, block = computed_source_with_block('computed source')
          copy = DataCycleCore::TestPreparations.create_content(
            template_name: 'Computed-Embedded-Copy',
            data_hash: { name: 'computed copy', copied_from: [source.id] }
          )

          assert_equal [block.id], copy.reload.embedded_value.pluck(:id)
          assert_equal [source.id, copy.id].sort, block.content_a.pluck(:id).sort
        end

        # set_data_hash stores a value passed for a computed attribute as well, and bulk_update
        # permits what a template sent by the client declares: only the compute's own output may
        # link a block another content holds.
        test 'a value passed for a computed attribute may not take up a block of another content' do
          victim, block = computed_source_with_block('computed victim')
          copy = DataCycleCore::TestPreparations.create_content(template_name: 'Computed-Embedded-Copy', data_hash: { name: 'computed attacker' })

          assert_raises(DataCycleCore::Error::Api::BadRequestError) do
            copy.set_data_hash(data_hash: { embedded_value: [{ id: block.id, name: 'pwned' }] }, current_user: tester)
          end

          assert_equal 'computed victim block', block.reload.name
          assert_equal [victim.id], block.content_a.pluck(:id)
        end

        # Once the compute has linked it, the source's block counts as the copy's own; a value passed
        # for the computed attribute still only links it, as its fields are the source's.
        test 'a value passed for a computed attribute only links a block the compute shared' do
          source, block = computed_source_with_block('shared source')
          copy = DataCycleCore::TestPreparations.create_content(template_name: 'Computed-Embedded-Copy', data_hash: { name: 'shared copy', copied_from: [source.id] })

          copy.set_data_hash(data_hash: { embedded_value: [{ id: block.id, name: 'renamed through the copy' }] }, current_user: tester)

          assert_equal [block.id], copy.reload.embedded_value.pluck(:id)
          assert_equal 'shared source block', block.reload.name
        end

        # Postgres resolves an id in any spelling of the uuid, and so does the guard: another
        # content's id in upper case names that content, not a block the save could create.
        test 'an upper-case spelling of a foreign id names the content it spells' do
          victim = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'spelling victim', potential_action: [{ name: 'victim action' }] })
          block = victim.potential_action.first
          parent = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'spelling attacker' })

          assert_raises(DataCycleCore::Error::Api::BadRequestError) do
            parent.set_data_hash(data_hash: { potential_action: [{ id: block.id.upcase, name: 'pwned' }] }, current_user: tester)
          end

          assert_equal 'victim action', block.reload.name
        end
      end
    end
  end
end
