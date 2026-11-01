# frozen_string_literal: true

module DataCycleCore
  module ExternalSystemExtensions
    # Resolves shared and credential-scoped step timestamps and dashboard state.
    # Full runs write shared entries; scoped runs write only their credential entry.
    module StepTimestamps
      # Worst to best; missing and unrecognized states are treated as unknown.
      STEP_STATUS_ORDER = ['error', 'running', 'unknown', 'finished'].freeze

      # These values follow the latest success, which may differ from the latest run.
      SUCCESS_STEP_KEYS = ['last_successful_try', 'last_successful_try_time'].freeze

      # Credential reads resolve the shared and scoped entries by recency.
      def step_timestamp(key, name, type, credential_key: nil)
        k = timestamp_key_for_step(name, type)
        shared = last_import_step_time_info[k]
        return shared&.dig(key.to_s) if credential_key.blank?

        nested = last_import_step_time_info.dig(k, 'credentials', credential_key)
        entry = if SUCCESS_STEP_KEYS.include?(key.to_s)
                  latest_successful_step_entry(shared, nested)
                else
                  freshest_step_entry(shared, nested)
                end

        entry&.dig(key.to_s)
      end

      # @return [ActiveSupport::TimeWithZone, nil] nil for a step this credential has no run on record for
      def last_try(name, type, credential_key: nil)
        step_timestamp(__method__, name, type, credential_key:)&.in_time_zone
      end

      # @return [ActiveSupport::TimeWithZone, nil] nil for a step that has never succeeded, which makes the next run a full one
      def last_successful_try(name, type, credential_key: nil)
        step_timestamp(__method__, name, type, credential_key:)&.in_time_zone
      end

      # @return [ActiveSupport::Duration, nil]
      def last_try_time(name, type, credential_key: nil)
        step_timestamp(__method__, name, type, credential_key:)&.then { |t| ActiveSupport::Duration.build(t) }
      end

      # @return [ActiveSupport::Duration, nil]
      def last_successful_try_time(name, type, credential_key: nil)
        step_timestamp(__method__, name, type, credential_key:)&.then { |t| ActiveSupport::Duration.build(t) }
      end

      # The point since which this credential (or the shared entry, unscoped) has been failing
      # without a success in between; nil once it has succeeded since, or if it never failed.
      # @return [ActiveSupport::TimeWithZone, nil]
      def failing_since(name, type, credential_key: nil)
        step_timestamp(__method__, name, type, credential_key:)&.in_time_zone
      end

      # The one entry actually representing this credential's (or the shared run's, unscoped)
      # current state. Deliberately not #last_successful_try's resolution, which prefers whichever
      # of shared/credential has the more recent success - the right rule for a sync cutoff, since a
      # full run genuinely does cover every credential. Failure checks also need this current
      # entry's failing_since so a stale full success cannot shorten a new credential's grace period.
      # @return [Hash, nil]
      def current_step_entry(name, type, credential_key: nil)
        shared, nested = step_entry_sources(timestamp_key_for_step(name, type))
        return shared if credential_key.blank?

        freshest_step_entry(shared, nested[credential_key])
      end

      # Mutates the shared or credential-scoped entry without persisting it.
      # @return [void]
      def set_import_step_time_info(import_step = nil, values = {}, credential_key: nil)
        return if import_step.blank? || values.blank?

        last_import_step_time_info[import_step] ||= {}

        if credential_key.present?
          last_import_step_time_info[import_step]['credentials'] ||= {}
          last_import_step_time_info[import_step]['credentials'][credential_key] ||= {}
          last_import_step_time_info[import_step]['credentials'][credential_key].merge!(values.stringify_keys)
        else
          last_import_step_time_info[import_step].merge!(values.stringify_keys)
        end

        invalidate_last_download_and_import
      end

      # Entries currently representing configured credentials; stale credentials are excluded.
      # A shared entry remains effective until every configured credential supersedes it.
      # @return [Array<Hash>]
      def effective_step_entries(step_key)
        effective_step_entries_from(*step_entry_sources(step_key))
      end

      # Effective entries by credential, ordered worst first for display.
      # @return [Hash{String => Hash}]
      def credential_step_infos(step_key)
        credential_step_infos_from(*step_entry_sources(step_key))
      end

      # Uses shared timestamps with an aggregate status, or aggregates scoped timestamps
      # when the step has never had a full run.
      def step_info_for(key)
        step_info_from(*step_entry_sources(key))
      end

      # Builds a dashboard row while resolving its sources only once.
      # @return [Hash, nil] nil for a step that has never run, which a row leaves out
      def step_row_info(key)
        shared, nested = step_entry_sources(key)
        info = step_info_from(shared, nested)
        return if info.blank?

        info.merge(
          'credentials' => credential_step_infos_from(shared, nested),
          'credentials_total' => configured_credential_keys.size
        )
      end

      # All credential keys configured on the system.
      # Uses the default credential set; scoped runs do not support type-split credentials.
      # @return [Array<String>]
      def configured_credential_keys
        @configured_credential_keys ||= Array.wrap(credentials).filter_map { |c| c['credential_key'] if c.is_a?(::Hash) }
      end

      private

      # Returns the shared entry and configured credential entries.
      # @return [Array(Hash, Hash{String => Hash})]
      def step_entry_sources(step_key)
        data = last_import_step_time_info[step_key.to_s] || {}

        [data.except('credentials').presence, (data['credentials'] || {}).slice(*configured_credential_keys)]
      end

      # Resolves effective entries without duplicating a shared entry.
      # @return [Array<Hash>]
      def effective_step_entries_from(shared, nested)
        entries = nested.keys.filter_map do |key|
          entry = freshest_step_entry(shared, nested[key])
          entry unless entry.equal?(shared)
        end

        entries << shared if shared.present? && !shared_step_entry_superseded?(shared, nested)
        entries
      end

      # Omits per-credential detail until a scoped entry exists.
      # @return [Hash{String => Hash}]
      def credential_step_infos_from(shared, nested)
        return {} if nested.blank?

        keys = shared.present? ? configured_credential_keys : nested.keys

        keys
          .index_with { |key| credential_step_entry(shared, nested[key]) }
          .sort_by { |key, entry| [step_status_rank(entry['status']), key] }
          .to_h
      end

      # #step_info_for over an already resolved pair.
      # @return [Hash]
      def step_info_from(shared, nested)
        return {} if shared.blank? && nested.blank?

        # Return a copy so callers cannot mutate the stored shared entry.
        return shared.merge('full_run_timestamps' => true) if nested.blank?

        entries = effective_step_entries_from(shared, nested)
        shared_effective = shared.present? && entries.any? { |entry| entry.equal?(shared) }

        (shared_effective ? shared.except('status') : aggregate_step_timestamps(entries)).merge(
          'status' => worst_step_status(entries.pluck('status')),
          'full_run_timestamps' => shared_effective
        )
      end

      # Flags whether the selected entry came from a credential-scoped run.
      # @return [Hash]
      def credential_step_entry(shared, nested)
        entry = freshest_step_entry(shared, nested)

        entry.merge('credential_scoped' => !entry.equal?(shared))
      end

      # Missing and unsupported statuses rank as unknown.
      # @return [Integer]
      def step_status_rank(status)
        STEP_STATUS_ORDER.index(status) || STEP_STATUS_ORDER.index('unknown')
      end

      # Parses each distinct timestamp once; string ordering is unsafe across UTC offsets.
      # @return [ActiveSupport::TimeWithZone, nil]
      def parsed_step_time(value)
        return if value.blank?

        (@parsed_step_times ||= {})[value] ||= value.in_time_zone
      end

      # Selects the entry with the latest successful run - where a credential is synced up to, since a
      # run covering every credential covered this one too. Not #freshest_step_entry: reading a
      # success off the entry that merely ran last let a credential's own failed or in-flight run
      # mask a successful full run, and the next run got no cutoff and downloaded everything.
      # @return [Hash, nil]
      def latest_successful_step_entry(shared, nested)
        [shared, nested]
          .select { |entry| entry&.dig('last_successful_try').present? }
          .max_by { |entry| parsed_step_time(entry['last_successful_try']) }
      end

      # Selects the entry with the latest run, successful or not - what a step last did, as opposed to
      # how far it is synced (#latest_successful_step_entry). A later full run supersedes an older
      # credential-scoped one this way instead of being shadowed by it forever.
      def freshest_step_entry(shared, nested)
        return shared if nested.blank?
        return nested if shared.blank?

        shared_try = parsed_step_time(shared['last_try'])
        nested_try = parsed_step_time(nested['last_try'])

        return nested if shared_try.blank?
        return shared if nested_try.blank?

        shared_try >= nested_try ? shared : nested
      end

      # True once every configured credential has superseded the shared entry.
      def shared_step_entry_superseded?(shared, nested)
        keys = configured_credential_keys
        return false if keys.blank?

        shared_try = parsed_step_time(shared['last_try'])
        return false if shared_try.blank?

        keys.all? do |key|
          nested_try = parsed_step_time(nested.dig(key, 'last_try'))
          nested_try.present? && nested_try > shared_try
        end
      end

      # Aggregates the latest try and oldest common success with their matching durations.
      def aggregate_step_timestamps(entries)
        latest_try = entries.select { |e| e['last_try'].present? }.max_by { |e| parsed_step_time(e['last_try']) }
        every_credential_succeeded = entries.pluck('last_successful_try').none?(&:blank?)
        oldest_success = entries.min_by { |e| parsed_step_time(e['last_successful_try']) } if every_credential_succeeded

        {
          'last_try' => latest_try&.dig('last_try'),
          'last_try_time' => latest_try&.dig('last_try_time'),
          'last_successful_try' => oldest_success&.dig('last_successful_try'),
          'last_successful_try_time' => oldest_success&.dig('last_successful_try_time')
        }
      end

      # Returns the worst status, or unknown for an empty set.
      def worst_step_status(stati)
        rank = stati.map { |status| step_status_rank(status) }.min

        rank.nil? ? 'unknown' : STEP_STATUS_ORDER[rank]
      end

      def download_accessors
        return @download_accessors if defined? @download_accessors

        @download_accessors = full_sorted_steps(:download)
          .map { |name| timestamp_key_for_step(name, :download).to_sym }
      end

      def import_accessors
        return @import_accessors if defined? @import_accessors

        @import_accessors = full_sorted_steps(:import)
          .map { |name| timestamp_key_for_step(name, :import).to_sym }
      end
    end
  end
end
