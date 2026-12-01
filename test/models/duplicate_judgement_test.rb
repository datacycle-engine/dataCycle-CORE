# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #47886: the stored answer of a language model about a duplicate candidate pair.
  class DuplicateJudgementTest < DataCycleCore::TestCases::ActiveSupportTestCase
    REASON = 'Gleicher Ort, gleiche Beschreibung.'

    before(:all) do
      @judge = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Duplicate-Judge-Test-System') { |s| s.identifier = 'duplicate-judge-test-system' }
    end

    setup do
      @original = create_content('Artikel', { name: "Judgement Original #{SecureRandom.hex(4)}" })
      @duplicate = create_content('Artikel', { name: "Judgement Duplicate #{SecureRandom.hex(4)}" })
    end

    def judge(thing, other, confirmed: true, reason: REASON)
      DataCycleCore::DuplicateJudgement.create!(thing:, duplicate: other, duplicate_method: 'embedding_distance', external_system: @judge, model: 'test/model', confirmed:, reason:)
    end

    def pair(method, score: 92)
      DataCycleCore::ThingDuplicate.create!(thing_id: @original.id, thing_duplicate_id: @duplicate.id, method:, score:)
    end

    def candidate_reasons(content)
      content.duplicate_candidates.pluck(:reason)
    end

    # @return [Hash{String => String, nil}] the reason each candidate row of +content+ carries, by method
    def reasons_by_method(content)
      content.duplicate_candidates.pluck(:duplicate_method, :reason).to_h
    end

    test 'a pair holds one judgement per rule, whichever end it is asked from' do
      judge(@original, @duplicate)

      assert_raises(ActiveRecord::RecordNotUnique) { judge(@duplicate, @original) }
      assert_equal 1, DataCycleCore::DuplicateJudgement.for_pair(@duplicate, @original).count

      DataCycleCore::DuplicateJudgement.create!(thing: @duplicate, duplicate: @original, duplicate_method: 'another_rule', external_system: @judge, confirmed: false)

      assert_equal 2, DataCycleCore::DuplicateJudgement.for_pair(@duplicate, @original).count
    end

    test 'the judgements of several pairs are found from either end' do
      third = create_content('Artikel', { name: "Judgement Third #{SecureRandom.hex(4)}" })
      judge(@duplicate, @original)
      judge(@original, third)

      assert_equal [@duplicate.id, third.id].sort, DataCycleCore::DuplicateJudgement.for_pairs(@original, [@duplicate, third.id]).map { |judgement| ([judgement.thing_id, judgement.thing_duplicate_id] - [@original.id]).first }.sort
    end

    # Postgres orders uuids by their bytes, as their lower case hex spelling sorts. In upper case,
    # A-F sort before a-f: B... would come first, and the pair would not be found.
    test 'an id in upper case finds its pair' do
      first = 'a0000000-0000-4000-8000-000000047886'
      second = 'b0000000-0000-4000-8000-000000047886'
      DataCycleCore::Thing.insert_all([first, second].map { |id| { id:, template_name: 'Artikel', created_at: Time.current, updated_at: Time.current } })
      DataCycleCore::DuplicateJudgement.create!(thing_id: first, thing_duplicate_id: second, duplicate_method: 'embedding_distance', external_system: @judge, confirmed: true)

      assert_equal 1, DataCycleCore::DuplicateJudgement.for_pair(second.upcase, first).count
      assert_equal 1, DataCycleCore::DuplicateJudgement.for_pair(first, second.upcase).count
    end

    test 'a content is no pair with itself' do
      assert_raises(ActiveRecord::StatementInvalid) { judge(@original, @original) }
    end

    test 'the candidates of a confirmed pair carry its reason from both ends' do
      pair('embedding_distance')
      judge(@duplicate, @original)

      assert_equal [REASON], candidate_reasons(@original)
      assert_equal [REASON], candidate_reasons(@duplicate)
    end

    # The model was asked by one rule about a pair that rule found: once that rule no longer pairs
    # the two - they left its bound, it was removed from the template - another rule's row of the
    # pair does not carry a verdict nobody keeps current.
    test 'only the row of the rule that asked carries the reason, and only while that row exists' do
      embedding = pair('embedding_distance')
      pair('only_title', score: 100)
      judge(@original, @duplicate)

      assert_equal({ 'embedding_distance' => REASON, 'only_title' => nil }, reasons_by_method(@original))

      embedding.destroy

      assert_equal({ 'only_title' => nil }, reasons_by_method(@original))

      pair('embedding_distance')

      assert_equal({ 'embedding_distance' => REASON, 'only_title' => nil }, reasons_by_method(@original))
    end

    # A rejection is stored so it is not paid for again, but it explains no candidate.
    test 'a rejected pair shows no reason' do
      pair('embedding_distance')
      judge(@original, @duplicate, confirmed: false, reason: 'Zwei Stationen eines Weges.')

      assert_equal [nil], candidate_reasons(@original)
    end

    test 'a judgement goes with either of its contents' do
      judge(@original, @duplicate)

      @duplicate.destroy_content

      assert_empty DataCycleCore::DuplicateJudgement.where(thing_id: @original.id)
    end

    test 'the judgements of a content are those of every pair it is part of' do
      third = create_content('Artikel', { name: "Judgement Third #{SecureRandom.hex(4)}" })
      judge(@original, @duplicate)
      judge(third, @original)
      judge(@duplicate, third)

      assert_equal 2, DataCycleCore::DuplicateJudgement.of(@original).count
      assert_equal 2, DataCycleCore::DuplicateJudgement.of(@original.id).count
    end
  end
end
