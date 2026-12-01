# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # PATCH /things/:id/compliance_apply: accepted final texts go back as one normal save. What is
  # pinned is what must not happen along the way: an untouched block lost or reordered, another
  # language changed, a stale text overwritten, marker markup stored, a version for nothing.
  class CompliancePixieApplyTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    FEATURE = DataCycleCore::Feature::CompliancePixie
    OPTED_IN = [['POI', 'description'], ['Ergänzende Information', 'description'], ['Ergänzende Information', 'name'], ['Embedded-Multiple-Templates-1', 'description']].freeze

    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
    end

    setup do
      sign_in(@current_user)
      @content = create_content('POI', {
        name: 'Hotel Lavendel',
        description: '<p>Unser nachhaltiges Hotel.</p>',
        additional_information: [
          { name: 'Anreise', description: '<p>Klimaneutral anreisen.</p>' },
          { name: 'Lage', description: '<p>Mitten im Tal.</p>' },
          { name: 'Siegel', description: '<p>Grünes Gipfel-Siegel.</p>' }
        ]
      })
      @blocks = @content.additional_information.to_a
    end

    # Opts in OPTED_IN and grants the check ability; +revoked+ and +read_only+ name owner-local
    # keys whose opt-in or editability is taken away for the block's duration.
    def with_compliance(revoked: [], read_only: [], &)
      allowed = ->(owner, key) { OPTED_IN.include?([owner&.template_name, key]) && revoked.exclude?(key) }
      editor = FEATURE.method(:editor_attribute_allowed?)

      FEATURE.stub(:allowed_attribute_key?, allowed) do
        FEATURE.stub(:user_can_check?, ->(owner, key, _user, **) { allowed.call(owner, key) }) do
          FEATURE.stub(:editor_attribute_allowed?, ->(key:, **kwargs) { read_only.exclude?(key.attribute_name_from_key) && editor.call(key:, **kwargs) }, &)
        end
      end
    end

    def stored(record, key = 'description', locale = 'de')
      record.reload.translations.find { |translation| translation.locale == locale }&.content&.dig(key)
    end

    def entry(record, final_value, key: 'description', block: nil, digest: nil)
      {
        field: { embedded_path: block ? [{ key: 'additional_information', id: block.id }] : [], key: },
        saved_value_digest: digest || FEATURE::Field.digest('de', stored(record, key)),
        final_value:
      }
    end

    def apply(fields, locale: 'de', check: 'empco')
      patch compliance_apply_thing_path(@content), params: { locale:, check:, fields: }.to_json, headers: JSON_HEADERS.merge('CONTENT_TYPE' => 'application/json')
      response.parsed_body
    end

    def versions
      @content.reload.histories.count
    end

    test 'accepted texts in several blocks and the root become one version, untouched blocks stay as they were' do
      before = versions
      untouched = stored(@blocks[1])

      body = with_compliance do
        apply([
                entry(@content, '<p>Unser Hotel.</p>'),
                entry(@blocks[0], '<p>Mit der Bahn anreisen.</p>', block: @blocks[0]),
                entry(@blocks[2], '<p>Gipfel-Siegel.</p>', block: @blocks[2]),
                entry(@blocks[2], 'Auszeichnung', key: 'name', block: @blocks[2])
              ])
      end

      assert_response :success
      assert_equal 'applied', body['status']
      assert_equal 4, body['applied'].size
      assert_equal before + 1, versions
      assert_equal '<p>Unser Hotel.</p>', stored(@content)
      assert_equal '<p>Mit der Bahn anreisen.</p>', stored(@blocks[0])
      assert_equal ['<p>Gipfel-Siegel.</p>', 'Auszeichnung'], [stored(@blocks[2]), stored(@blocks[2], 'name')]
      assert_equal untouched, stored(@blocks[1])
      assert_equal @blocks.map(&:id), @content.reload.additional_information.map(&:id)
      assert_equal FEATURE::Field.digest('de', '<p>Mit der Bahn anreisen.</p>'), body['applied'].second['saved_value_digest']
    end

    test 'another language of the same content stays unchanged' do
      I18n.with_locale(:en) { @content.set_data_hash(data_hash: { 'description' => '<p>Our sustainable hotel.</p>' }, current_user: @current_user) }

      with_compliance { apply([entry(@content, '<p>Unser Hotel.</p>')]) }

      assert_equal '<p>Our sustainable hotel.</p>', stored(@content, 'description', 'en')
      assert_equal '<p>Unser Hotel.</p>', stored(@content)
    end

    test 'stale, read-only, revoked and unchanged fields are skipped, the rest is applied' do
      fields = [
        entry(@blocks[0], '<p>Mit der Bahn.</p>', block: @blocks[0]),
        entry(@blocks[1], '<p>Im Tal.</p>', block: @blocks[1], digest: FEATURE::Field.digest('de', '<p>älter</p>')),
        entry(@blocks[2], 'Neu', key: 'name', block: @blocks[2]),
        entry(@content, stored(@content)),
        entry(@blocks[2], '<p>Siegel.</p>', block: @blocks[2])
      ]

      body = with_compliance(revoked: ['name']) { apply(fields) }

      assert_equal 'partial', body['status']
      assert_equal 2, body['applied'].size
      assert_equal({ 'stale' => 1, 'not_eligible' => 1, 'unchanged' => 1 }, body['skipped'].pluck('reason').tally)
      assert_equal '<p>Mitten im Tal.</p>', stored(@blocks[1])
      assert_equal 'Siegel', stored(@blocks[2], 'name')
    end

    test 'a read-only field is skipped and nothing else is touched' do
      before = versions

      body = with_compliance(read_only: ['description']) { apply([entry(@content, '<p>Unser Hotel.</p>')]) }

      assert_equal ['unchanged', ['not_editable']], [body['status'], body['skipped'].pluck('reason')]
      assert_equal before, versions
    end

    test 'nothing to apply and nothing applicable record no version' do
      before = versions

      with_compliance do
        assert_equal 'unchanged', apply([])['status']
        assert_equal 'unchanged', apply([entry(@content, stored(@content))])['status']
      end

      assert_equal before, versions
    end

    test 'marker markup and scripts sent back are not stored' do
      with_compliance do
        apply([entry(@content, '<p>Unser <span class="dc-compliance-finding" data-finding="f1">Hotel</span>.</p><script>alert(1)</script>')])
      end

      assert_equal '<p>Unser Hotel.</p>', stored(@content)
    end

    test 'a block that was deleted, a foreign block and a duplicate refuse the whole request' do
      other = create_content('POI', { name: 'Fremd', additional_information: [{ name: 'X', description: '<p>x</p>' }] })
      foreign = other.additional_information.first

      with_compliance do
        apply([entry(@content, '<p>Neu</p>'), entry(foreign, '<p>y</p>', block: foreign)])

        assert_equal ['invalid_field', 422], [response.parsed_body.dig('error', 'code'), response.status]

        apply([entry(@content, '<p>Neu</p>'), entry(@content, '<p>Anders</p>')])

        assert_equal ['duplicate_field', 422], [response.parsed_body.dig('error', 'code'), response.status]

        apply([{ field: { key: 'description' }, saved_value_digest: 'sha256:x', final_value: 'a' }])

        assert_equal ['invalid_request', 400], [response.parsed_body.dig('error', 'code'), response.status]

        apply([{ field: { key: 'description' }, saved_value_digest: FEATURE::Field.digest('de', stored(@content)), final_value: nil }])

        assert_equal ['invalid_request', 400], [response.parsed_body.dig('error', 'code'), response.status]
      end

      assert_equal '<p>Unser nachhaltiges Hotel.</p>', stored(@content)
    end

    test 'a reordered block is still found by its id and keeps its new place' do
      DataCycleCore::ContentContent.where(content_a_id: @content.id, content_b_id: @blocks[0].id).update_all(order_a: 10)
      order = @content.reload.additional_information.map(&:id)

      with_compliance { apply([entry(@blocks[0], '<p>Mit der Bahn.</p>', block: @blocks[0])]) }

      assert_equal 'applied', response.parsed_body['status']
      assert_equal order, @content.reload.additional_information.map(&:id)
    end

    test 'a text changed between check and apply is not overwritten' do
      digest = FEATURE::Field.digest('de', stored(@blocks[0]))
      I18n.with_locale(:de) do
        @content.set_data_hash(data_hash: { 'additional_information' => @blocks.map { |block| { 'id' => block.id } }.tap { |list| list[0]['description'] = '<p>Neu von jemand anderem.</p>' } }, current_user: @current_user)
      end

      body = with_compliance { apply([entry(@blocks[0], '<p>Mit der Bahn.</p>', block: @blocks[0], digest:)]) }

      assert_equal ['unchanged', ['stale']], [body['status'], body['skipped'].pluck('reason')]
      assert_equal '<p>Neu von jemand anderem.</p>', stored(@blocks[0])
    end

    test 'another user holding the content lock blocks everything' do
      skip 'content locks are not enabled in this app' unless @content.respond_to?(:lock) && DataCycleCore::Feature::ContentLock.enabled?

      DataCycleCore::Thing.where(id: @content.id).create_locks(user: User.find_by(email: 'tester@datacycle.at'))

      with_compliance { apply([entry(@content, '<p>Unser Hotel.</p>')]) }

      assert_equal ['content_locked', 409], [response.parsed_body.dig('error', 'code'), response.status]
      assert_equal '<p>Unser nachhaltiges Hotel.</p>', stored(@content)
    end

    test 'a block of a relation offering several templates is written with its template' do
      entity = create_content('Embedded-Multiple-Templates-Entity-1', {
        name: 'Mehrere Vorlagen',
        embedded_creative_work: [{ template_name: 'Embedded-Multiple-Templates-1', name: 'Block', description: '<p>Nachhaltig.</p>' }]
      })
      block = entity.embedded_creative_work.first
      field = { embedded_path: [{ key: 'embedded_creative_work', id: block.id }], key: 'description' }

      with_compliance do
        patch compliance_apply_thing_path(entity), params: { locale: 'de', check: 'empco', fields: [{ field:, saved_value_digest: FEATURE::Field.digest('de', stored(block)), final_value: '<p>Fair.</p>' }] }.to_json, headers: JSON_HEADERS.merge('CONTENT_TYPE' => 'application/json')
      end

      assert_equal 'applied', response.parsed_body['status']
      assert_equal '<p>Fair.</p>', stored(block)
    end

    test 'escaped marker markup does not come back to life on save' do
      with_compliance do
        apply([entry(@content, '<p>Unser &lt;span class="dc-compliance-finding" data-finding="f1"&gt;Hotel&lt;/span&gt;.</p>')])
      end

      assert_no_match(/dc-compliance-finding|data-finding/, stored(@content))
    end

    test 'an unknown check is refused' do
      with_compliance { apply([entry(@content, '<p>Unser Hotel.</p>')], check: 'unknown') }

      assert_equal ['invalid_check', 422], [response.parsed_body.dig('error', 'code'), response.status]
    end

    test 'the content lock of the user applying does not block' do
      skip 'content locks are not enabled in this app' unless DataCycleCore::Feature::ContentLock.enabled?

      DataCycleCore::Thing.where(id: @content.id).create_locks(user: @current_user)

      body = with_compliance { apply([entry(@content, '<p>Unser Hotel.</p>')]) }

      assert_equal 'applied', body['status']
    end

    test 'an expired lock of another user does not block' do
      skip 'content locks are not enabled in this app' unless DataCycleCore::Feature::ContentLock.enabled?

      DataCycleCore::Thing.where(id: @content.id).create_locks(user: User.find_by(email: 'tester@datacycle.at'))
      DataCycleCore::ContentLock.where(activitiable_id: @content.id).update_all(updated_at: 1.day.ago)

      body = with_compliance { apply([entry(@content, '<p>Unser Hotel.</p>')]) }

      assert_equal 'applied', body['status']
    end

    test 'a block deleted while applying refuses the request' do
      original = DataCycleCore::Feature::CompliancePixie::ApplyService.instance_method(:lock_rows)
      DataCycleCore::Feature::CompliancePixie::ApplyService.define_method(:lock_rows) do |fields|
        fields.each { |field| field.owner.destroy if field.owner.embedded? }
        original.bind_call(self, fields)
      end

      with_compliance { apply([entry(@blocks[0], '<p>Mit der Bahn.</p>', block: @blocks[0])]) }

      assert_equal ['invalid_field', 422], [response.parsed_body.dig('error', 'code'), response.status]
    ensure
      DataCycleCore::Feature::CompliancePixie::ApplyService.define_method(:lock_rows, original)
    end

    test 'a failed save rolls back and reports no applied field' do
      before = versions

      # writes first, then fails like a validation error would: only the transaction can undo it
      failing = DataCycleCore::Thing.find(@content.id)
      failing.define_singleton_method(:set_data_hash_with_translations) do |**options|
        super(**options)
        false
      end
      find_by = DataCycleCore::Thing.method(:find_by)

      DataCycleCore::Thing.stub(:find_by, ->(*args, **kwargs) { kwargs[:id] == @content.id ? failing : find_by.call(*args, **kwargs) }) do
        with_compliance { apply([entry(@content, '<p>Unser Hotel.</p>')]) }
      end

      assert_equal ['validation_failed', 422], [response.parsed_body.dig('error', 'code'), response.status]
      assert_equal before, versions
      assert_equal '<p>Unser nachhaltiges Hotel.</p>', stored(@content)
    end
  end
end
