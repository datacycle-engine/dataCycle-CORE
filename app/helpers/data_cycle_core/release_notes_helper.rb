# frozen_string_literal: true

module DataCycleCore
  # The mark on the menu button and on the release notes link inside the menu, both rendered for a
  # signed-in user only.
  module ReleaseNotesHelper
    # Runs on every page, so a RELEASE_NOTES.md that fails to parse - `ReleaseNotes.all` raises
    # Encoding::CompatibilityError on a Latin-1 title - is reported and costs the menu its mark,
    # while /release_notes still fails on it.
    #
    # @return [Boolean] whether a module has a release the current user has not been shown
    def unread_release_notes?
      Rails.error.handle(fallback: -> { false }) do
        DataCycleCore::ReleaseNotes::SeenVersions.new(current_user).anything_unread?
      end
    end
  end
end
