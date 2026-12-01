# frozen_string_literal: true

module DataCycleCore
  # Both pages open what the current user has not read and record it as seen before rendering, so the
  # menu's dot is gone on the page that showed it and a reload shows those releases as read.
  class ReleaseNotesController < ApplicationController
    def index
      @release_notes = DataCycleCore::ReleaseNotes.all
      @unread_releases_by_slug = @release_notes.to_h { |notes| [notes.slug, seen_versions.unread_releases(notes)] }
      seen_versions.mark_seen(@release_notes)
    end

    def show
      @notes = DataCycleCore::ReleaseNotes.find(params[:slug])
      raise ActiveRecord::RecordNotFound if @notes.nil?

      @unread_releases = seen_versions.unread_releases(@notes)
      seen_versions.mark_seen([@notes])
    end

    private

    def seen_versions
      @seen_versions ||= DataCycleCore::ReleaseNotes::SeenVersions.new(current_user)
    end
  end
end
