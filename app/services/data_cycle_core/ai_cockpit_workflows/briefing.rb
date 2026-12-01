# frozen_string_literal: true

module DataCycleCore
  class AiCockpitWorkflows
    # The briefing under the greeting of the start page, after the aiCockpit design's revision of
    # 16.11.2026 (ux.pixelpoint.dev/aihangar/aicockpit-demo.html, ckBrief): at most two sentences on
    # the workflows' last runs.
    #
    # On a Monday without failures two successful runs of the weekend or more make one sentence.
    # Otherwise the latest success of the last six days comes first, then the failure, which a
    # paused schedule does not excuse, or the number of failures beyond one. Without either the
    # briefing names what runs, and without that it says nothing.
    class Briefing
      # kind is :weekend, :success, :failure, :failures or :running; card is the workflow a sentence
      # names, count the number of workflows one counts
      Sentence = Data.define(:kind, :card, :count) do
        # :nodoc:
        def initialize(kind:, card: nil, count: nil)
          super
        end
      end

      # how many days back a success still counts, today being the 0th
      SUCCESS_DAYS = 6

      # @param cards [Array<Card>]
      # @param now [ActiveSupport::TimeWithZone]
      def initialize(cards, now:)
        @cards = cards
        @today = now.to_date
      end

      # @return [Array<Sentence>]
      def sentences
        return [Sentence.new(kind: :weekend, count: weekend_runs.size)] if @today.monday? && failures.empty? && weekend_runs.many?

        sentences = [success_sentence, failure_sentence].compact
        return sentences if sentences.any?

        running = @cards.find(&:running?)
        running ? [Sentence.new(kind: :running, card: running)] : []
      end

      private

      def success_sentence
        card = successes.select { |success| days_ago(success) <= SUCCESS_DAYS }.max_by { |success| success.last_execution[:started_at] }
        Sentence.new(kind: :success, card:) if card
      end

      def failure_sentence
        return Sentence.new(kind: :failure, card: failures.first) if failures.one?

        Sentence.new(kind: :failures, count: failures.size) if failures.many?
      end

      def failures
        @failures ||= @cards.select(&:failed?)
      end

      # the successes of the Saturday and the Sunday before, which a Monday sums up
      def weekend_runs
        successes.select { |success| days_ago(success) <= 2 && started_on(success).on_weekend? }
      end

      def successes
        @successes ||= @cards.select { |card| card.last_execution&.dig(:status) == :success && card.last_execution[:started_at] }
      end

      def days_ago(card)
        (@today - started_on(card)).to_i
      end

      def started_on(card)
        card.last_execution[:started_at].in_time_zone.to_date
      end
    end
  end
end
