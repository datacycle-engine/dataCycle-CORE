# frozen_string_literal: true

module DataCycleCore
  module Feature
    class CompliancePixie < Base
      # Writes the final texts a reviewer accepted back into one content, as one normal save. The
      # request, the skip reasons and the recorded version are specified in
      # guides/features/compliance_pixie.md ("Routes").
      #
      # Like a normal save, apply locks every block before its parent and the root last; beyond
      # that the orders differ (apply by depth, then id; a save subtree by subtree in relation
      # order). A writer changing the same blocks can therefore still deadlock with apply:
      # PostgreSQL aborts one of the two, and apply answers concurrent_update.
      class ApplyService
        MAX_FIELDS = 200
        DIGEST = /\Asha256:\h{64}\z/

        # @param root [DataCycleCore::Thing] persisted, non-embedded, update authorized by the caller
        # @param user [DataCycleCore::User]
        # @param locale [String] content locale the texts were checked in
        # @param check_id [String] e.g. empco
        # @param fields [Array] client entries { field:, saved_value_digest:, final_value: }
        # @param ui_locale [String, Symbol]
        def initialize(root:, user:, locale:, check_id:, fields:, ui_locale:)
          @root = root
          @user = user
          @locale = locale.to_s
          @check_id = check_id
          @fields = fields
          @ui_locale = ui_locale
        end

        # @return [Hash] { status: applied | partial | unchanged, applied: [], skipped: [], errors: [] }
        # @raise [RequestError] invalid_request, invalid_field, forbidden, duplicate_field,
        #   content_locked or validation_failed; nothing is written then
        def call
          entries = parse(@fields)
          raise RequestError, 'content_locked' if foreign_lock?

          resolver = FieldResolver.new(root: @root, user: @user, locale: @locale, ui_locale: @ui_locale)
          targets = entries.map { |entry| entry.merge(target: resolver.resolve_saved(entry[:field])) }
          refuse_duplicates!(targets)
          refuse_unknown_check!(targets)

          accepted, skipped = write(targets)
          applied = accepted.map { |target| applied_entry(target) }

          { status: status(applied, skipped), applied:, skipped:, errors: [] }
        end

        private

        def parse(fields)
          fields = fields.to_unsafe_h.values if fields.respond_to?(:to_unsafe_h)
          fields = [] if fields.nil?
          raise RequestError, 'invalid_request' unless fields.is_a?(::Array) && fields.size <= MAX_FIELDS

          fields.map do |entry|
            entry = RequestError.request_hash(entry)
            raise RequestError, 'invalid_request' unless entry[:saved_value_digest].is_a?(::String) && entry[:saved_value_digest].match?(DIGEST)
            raise RequestError, 'invalid_request' unless entry[:final_value].is_a?(::String)

            { field: entry[:field], saved_value_digest: entry[:saved_value_digest], final_value: entry[:final_value] }
          end
        end

        def foreign_lock?
          lock = @root.try(:lock)
          lock.present? && lock.user_id != @user.id
        end

        # The same text addressed twice, even through two descriptors, is refused, since only
        # one of the two final values could win.
        def refuse_duplicates!(targets)
          identities = targets.map { |target| target[:target] ? [target[:target].owner.id, target[:target].key] : target[:field].to_json }
          raise RequestError, 'duplicate_field' if identities.uniq.size != identities.size
        end

        # A check no target and not the feature itself configures is a wrong request, not a
        # list of not_eligible fields.
        def refuse_unknown_check!(targets)
          return if CompliancePixie.known_check?(@root, nil, @check_id, @locale)
          return if targets.any? { |target| target[:target] && CompliancePixie.known_check?(target[:target].owner, target[:target].key, @check_id, @locale) }

          raise RequestError, 'invalid_check' if targets.any?
        end

        def write(targets)
          accepted = []
          skipped = []

          ActiveRecord::Base.transaction do
            lock_rows(targets.filter_map { |target| target[:target] })
            targets.each do |target|
              reason = skip_reason(target)
              reason ? skipped << { field: target[:target]&.descriptor || target[:field], reason: } : accepted << target
            end
            next if accepted.empty?

            saved = I18n.with_locale(@locale) do
              @root.set_data_hash_with_translations(data_hash: data_hash(accepted), current_user: @user, version_name: version_name(accepted))
            end
            raise ActiveRecord::Rollback unless saved

            @written = true
          end
          raise RequestError, 'validation_failed' if accepted.any? && !@written

          [accepted, skipped]
        rescue ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout
          raise RequestError, 'concurrent_update', cause: nil
        rescue ActiveRecord::RecordNotFound # a block deleted after it was resolved
          raise RequestError, 'invalid_field', cause: nil
        end

        # Deepest blocks first, then their parents, the root last, so every block is locked before
        # its parent, as set_data_hash writes them. Each level goes by id, every record together
        # with its translation row.
        def lock_rows(fields)
          levels = fields.flat_map { |field| field.embedded_path.each_with_index.map { |entry, depth| [depth, entry[:id]] } }.uniq
          ids = levels.sort_by { |depth, id| [-depth, id] }.map(&:last).uniq + [@root.id]

          ids.each do |id|
            DataCycleCore::Thing.where(id:).lock.load
            DataCycleCore::Thing::Translation.where(thing_id: id, locale: @locale).lock.load
          end
          fields.each { |field| field.owner.reload }
        end

        def skip_reason(target)
          field = target[:target]
          return 'not_eligible' if field.nil? || CompliancePixie.offered_check(field.owner, field.key, @check_id, @locale).nil?
          return 'not_editable' unless field.editable
          return 'stale' unless field.saved_value_digest == target[:saved_value_digest]

          target[:value] = final_value(field, target[:final_value])
          'unchanged' if convert(field, target[:value]) == convert(field, field.raw_value)
        end

        def convert(field, value)
          DataCycleCore::MasterData::DataConverter.convert_to_type('string', value, field.definition)
        end

        # The reviewed value, chosen so that what normal persistence makes of it holds no compliance
        # marker. Conversion decodes entities before it sanitizes, so an escaped
        # &lt;span class="dc-compliance-finding"&gt; would come back as a real marker: strip, convert
        # and strip again until conversion no longer changes the result.
        def final_value(field, value)
          return value unless field.editor_kind == 'rich_text'

          value = ReviewFragment.strip_markers(value)
          3.times do
            converted = convert(field, value).to_s
            stripped = ReviewFragment.strip_markers(converted)
            return value if stripped == converted

            value = stripped
          end
          value
        end

        # Named after the check as the first accepted field configures it, e.g.
        # "compliancePixie: EmpCo-Prüfung".
        def version_name(accepted)
          field = accepted.first[:target]
          check = CompliancePixie.offered_check(field.owner, field.key, @check_id, @locale)

          "compliancePixie: #{check&.dig('title') || @check_id}"
        end

        # One hash for the root: its own fields directly, each embedded relation that holds an
        # accepted field as the full, ordered list of its blocks in this locale, untouched ones
        # by id alone. The list has to be complete because set_embedded deletes every block it is
        # not given.
        def data_hash(accepted, owner = @root, depth = 0)
          here, below = accepted.partition { |target| target[:target].embedded_path.size == depth }
          hash = {}
          here.each { |target| assign(hash, owner, target[:target].key, target[:value]) }

          below.group_by { |target| target[:target].embedded_path[depth][:key] }.each do |relation, targets|
            definition = owner.properties_for(relation)
            blocks = CompliancePixie.embedded_blocks(owner, relation, definition, @locale)

            hash[relation] = blocks.map do |block|
              mine = targets.select { |target| target[:target].embedded_path[depth][:id] == block.id }
              next { 'id' => block.id } if mine.empty?

              # a relation offering several templates refuses a block without its template_name
              { 'id' => block.id, 'template_name' => block.template_name }.merge(data_hash(mine, block, depth + 1))
            end
          end

          hash
        end

        # address[description] keeps the address object's other values.
        def assign(hash, owner, key, value)
          path = key.attribute_path_from_key
          return hash[path.first] = value if path.size == 1

          hash[path.first] ||= I18n.with_locale(@locale) { owner.try(path.first).to_h.deep_stringify_keys }
          path[1...-1].reduce(hash[path.first]) { |object, part| object[part] ||= {} }[path.last] = value
        end

        def applied_entry(target)
          field = target[:target]
          field.owner.reload

          { field: field.descriptor, value: field.raw_value, saved_value_digest: field.saved_value_digest }
        end

        def status(applied, skipped)
          return 'unchanged' if applied.empty?

          skipped.empty? ? 'applied' : 'partial'
        end
      end
    end
  end
end
