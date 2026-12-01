# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # How apply (ApplyService#write) keeps another editor's save from being lost, and how deep it
  # writes. The suite runs every class inside one transaction, so a second connection never sees
  # the test's rows. Instead of racing two connections, these tests pin our part: the comparison
  # after the row locks, and which rows are locked in which order before anything is written.
  # That a locked row makes a concurrent UPDATE wait is PostgreSQL's FOR UPDATE.
  class CompliancePixieApplyLockingTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include DataCycleCore::CompliancePixieTestHelper

    FEATURE = DataCycleCore::Feature::CompliancePixie
    OPTED_IN = [['POI', 'description'], ['Ergänzende Information', 'description'], ['Antwort', 'text']].freeze

    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
    end

    setup do
      sign_in(@current_user)
    end

    def stored(record, key = 'description', locale = 'de')
      DataCycleCore::Thing::Translation.find_by(thing_id: record.id, locale:)&.content&.dig(key)
    end

    def apply(root, fields)
      patch compliance_apply_thing_path(root), params: { locale: 'de', check: 'empco', fields: }.to_json, headers: JSON_HEADERS.merge('CONTENT_TYPE' => 'application/json')
      response.parsed_body
    end

    def entry(path, key, saved, final_value)
      { field: { embedded_path: path, key: }, saved_value_digest: FEATURE::Field.digest('de', saved), final_value: }
    end

    # Runs +hook+ with the resolved fields right before ApplyService#lock_rows takes its locks, for
    # the block's duration.
    def before_locks(hook)
      original = FEATURE::ApplyService.instance_method(:lock_rows)
      FEATURE::ApplyService.define_method(:lock_rows) do |fields|
        hook.call(fields)
        original.bind_call(self, fields)
      end
      FEATURE::ApplyService.send(:private, :lock_rows)
      yield
    ensure
      FEATURE::ApplyService.define_method(:lock_rows, original)
      FEATURE::ApplyService.send(:private, :lock_rows)
    end

    test 'a save after the check but before the locks makes the field stale, and is kept' do
      content = create_content('POI', { name: 'Hotel Lavendel', description: '<p>Unser nachhaltiges Hotel.</p>' })
      # the fields have read their value before the other save; only the reload after the locks
      # lets the comparison see what that save wrote
      elsewhere = lambda do |fields|
        fields.each(&:saved_value_digest)
        I18n.with_locale(:de) { DataCycleCore::Thing.find(content.id).set_data_hash(data_hash: { 'description' => '<p>Von anderswo.</p>' }, current_user: @current_user) }
      end

      result = before_locks(elsewhere) do
        with_compliance { apply(content, [entry([], 'description', '<p>Unser nachhaltiges Hotel.</p>', '<p>Unser Hotel.</p>')]) }
      end

      assert_equal ['stale'], result['skipped'].pluck('reason')
      assert_empty result['applied']
      assert_equal '<p>Von anderswo.</p>', stored(content)
    end

    # T11's content check offers a retry for this answer (retryable: true).
    test 'a deadlock or lock timeout answers concurrent_update and writes nothing' do
      content = create_content('POI', { name: 'Hotel Lavendel', description: '<p>Unser nachhaltiges Hotel.</p>' })

      [ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout].each do |error|
        versions = content.histories.count
        result = before_locks(->(_fields) { raise error }) do
          with_compliance { apply(content, [entry([], 'description', '<p>Unser nachhaltiges Hotel.</p>', '<p>Unser Hotel.</p>')]) }
        end

        assert_equal [409, 'concurrent_update', true], [response.status, result.dig('error', 'code'), result.dig('error', 'retryable')], error.name
        assert_equal '<p>Unser nachhaltiges Hotel.</p>', stored(content)
        assert_equal versions, content.histories.count
      end
    end

    test 'every block on the way and the root are locked, deepest first, before anything is written' do
      content = create_content('POI', { name: 'Hotel Lavendel', description: '<p>Grün.</p>', additional_information: [{ name: 'Anreise', description: '<p>Klimaneutral.</p>' }] })
      block = content.additional_information.first
      statements = []
      subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
        binds = payload[:type_casted_binds]
        statements << [payload[:sql], Array(binds.respond_to?(:call) ? binds.call : binds).map(&:to_s)]
      end

      with_compliance do
        apply(content, [
                entry([], 'description', '<p>Grün.</p>', '<p>Neu.</p>'),
                entry([{ key: 'additional_information', id: block.id }], 'description', '<p>Klimaneutral.</p>', '<p>Mit der Bahn.</p>')
              ])
      end
      ActiveSupport::Notifications.unsubscribe(subscriber)

      content_tables = /"(things|thing_translations)"/
      locks = statements.each_index.select { |i| statements[i][0].include?('FOR UPDATE') && statements[i][0].match?(content_tables) }
      locked = locks.map { |i| [statements[i][0][/FROM "(\w+)"/, 1], ([block.id, content.id] & statements[i][1]).first] }
      first_write = statements.index { |sql, _| sql.match?(/\A\s*(UPDATE|INSERT INTO) "(things|thing_translations)"/) }

      assert_equal [['things', block.id], ['thing_translations', block.id], ['things', content.id], ['thing_translations', content.id]], locked
      assert_operator locks.max, :<, first_write
      assert_equal '<p>Neu.</p>', stored(content)
      assert_equal '<p>Mit der Bahn.</p>', stored(block)
    end

    test 'a field two blocks deep is written in its language only, its neighbours untouched' do
      quiz = create_content('Quiz', { name: 'Klimaquiz', question: [
                              { name: 'Frage 1', text: '<p>Was ist grün?</p>', accepted_answer: [{ text: '<p>Ein Wald.</p>' }],
                                suggested_answer: [{ text: '<p>Ein Kohlekraftwerk.</p>' }, { text: '<p>Unser klimaneutrales Hotel.</p>' }] },
                              { name: 'Frage 2', text: '<p>Was ist blau?</p>' }
                            ] })
      question, other_question = quiz.question.to_a
      right = question.accepted_answer.first
      untouched, answer = question.suggested_answer.to_a
      I18n.with_locale(:en) { answer.set_data_hash(data_hash: { 'text' => '<p>Our climate-neutral hotel.</p>' }, current_user: @current_user) }
      # the second of two blocks on both levels, so both relations are rebuilt in full
      path = [{ key: 'question', id: question.id }, { key: 'suggested_answer', id: answer.id }]

      result = with_compliance { apply(quiz, [entry(path, 'text', '<p>Unser klimaneutrales Hotel.</p>', '<p>Unser Hotel.</p>')]) }

      assert_equal 1, result['applied'].size
      assert_equal '<p>Unser Hotel.</p>', stored(answer, 'text')
      assert_equal '<p>Our climate-neutral hotel.</p>', stored(answer, 'text', 'en')
      assert_equal '<p>Ein Kohlekraftwerk.</p>', stored(untouched, 'text')
      assert_equal '<p>Ein Wald.</p>', stored(right, 'text')
      assert_equal '<p>Was ist grün?</p>', stored(question, 'text')
      assert_equal [untouched.id, answer.id], question.reload.suggested_answer.pluck(:id)
      assert_equal [right.id], question.accepted_answer.pluck(:id)
      assert_equal [question.id, other_question.id], quiz.reload.question.pluck(:id)
      assert_equal '<p>Was ist blau?</p>', stored(other_question, 'text')
    end
  end
end
