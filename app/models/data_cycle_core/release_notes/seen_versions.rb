# frozen_string_literal: true

module DataCycleCore
  class ReleaseNotes
    # The newest version of each module a user has been shown, kept in their additional_attributes as
    # `{ 'release_notes_seen' => { 'project' => '26.11.02', 'data-cycle-core' => '26.11.01' } }`.
    #
    # Versions rather than the date of the last visit: a gem's release is dated when the gem was
    # released, so dc-sync 26.11.06 of 2026-11-10 can reach an installation weeks later, after a
    # visit that a date would count as having seen it.
    class SeenVersions
      KEY = 'release_notes_seen'

      def initialize(user)
        @user = user
      end

      # Reads ReleaseNotes.newest_versions, kept per process, rather than #unread_releases, which renders
      # every module: the menu asks on every page. The two agree, as ReleaseNotes#releases_since is
      # empty exactly when the version the user was shown is the newest.
      #
      # @return [Boolean] whether a module has a release the user has not been shown
      def anything_unread?
        DataCycleCore::ReleaseNotes.newest_versions.any? { |slug, version| versions[slug] != version }
      end

      # @param notes [ReleaseNotes]
      # @return [Array<Release>] the releases of +notes+ the user has not been shown, newest first
      def unread_releases(notes)
        notes.releases_since(versions[notes.slug])
      end

      # Records the newest release of each of +release_notes+ as shown. A visit is no edit of the
      # user, so it skips the callbacks and leaves updated_at at the last one.
      #
      # @param release_notes [Array<ReleaseNotes>]
      def mark_seen(release_notes)
        newest = release_notes.to_h { |notes| [notes.slug, notes.version] }.compact
        return if versions.slice(*newest.keys) == newest

        @user.update_column(:additional_attributes, (@user.additional_attributes || {}).merge(KEY => versions.merge(newest)))
      end

      private

      # additional_attributes takes any value through the user form and the user API: a list stored
      # under KEY would otherwise raise TypeError (`['x']['project']`) in every page's menu and on
      # /release_notes, before #mark_seen could replace it.
      def versions
        stored = @user.additional_attributes&.dig(KEY)
        stored.is_a?(Hash) ? stored : {}
      end
    end
  end
end
