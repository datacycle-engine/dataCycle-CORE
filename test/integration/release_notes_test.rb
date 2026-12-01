# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ReleaseNotesTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    setup do
      @user = DataCycleCore::User.find_by(email: 'guest@datacycle.at')
      sign_in(@user)
    end

    test 'index lists the host project and every module shipping RELEASE_NOTES.md' do
      get release_notes_path

      assert_response :success
      assert_select '.accordion-item', minimum: 2
      assert_select '.accordion-title', text: /Test-Projekt/
      assert_select '.accordion-title', text: /dataCycle CORE/
      assert_select '.accordion-title .version', text: '1.0.0'
    end

    test 'the permalink of a module sits outside the accordion toggle' do
      get release_notes_path

      assert_response :success
      assert_select '.accordion-item a.permalink[href=?]', release_notes_module_path(DataCycleCore::ReleaseNotes::PROJECT_SLUG)
      assert_select '.accordion-item > a.permalink', 0
    end

    test 'a module page renders that module only' do
      get release_notes_module_path(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_response :success
      assert_select 'main h1', text: 'Test-Projekt'
      assert_no_match(/dataCycle CORE/, response.body)
    end

    test 'with nothing unread, every release of a module starts closed, the newest too' do
      seen_versions!(DataCycleCore::ReleaseNotes.newest_versions)

      get release_notes_module_path(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_response :success
      assert_select '.release-notes-releases[data-accordion] > li.release-notes-release', 3
      assert_select 'li.release-notes-release.is-active', 0
      assert_select '.release-notes-unread', 0
    end

    test 'the releases above the version last shown start open as unread, the ones below it closed' do
      seen_versions!(DataCycleCore::ReleaseNotes::PROJECT_SLUG => '0.8.0')

      get release_notes_module_path(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_response :success
      assert_equal ['1.0.0', '0.9.0'], css_select('li.release-notes-release.is-active .release-notes-version').map(&:text)
      assert_equal ['1.0.0', '0.9.0'], css_select('li.release-notes-release:has(.release-notes-unread) .release-notes-version').map(&:text)
    end

    test 'a first visit opens every module, with its newest release as unread' do
      modules = DataCycleCore::ReleaseNotes.newest_versions.size

      get release_notes_path

      assert_response :success
      assert_select '.release-notes-overview > li.accordion-item.is-active', modules
      assert_select '.release-notes-overview > li.accordion-item > .accordion-title .release-notes-unread', count: modules, text: '1 ungelesen'
    end

    test 'with nothing unread, every module starts closed' do
      seen_versions!(DataCycleCore::ReleaseNotes.newest_versions)

      get release_notes_path

      assert_response :success
      assert_select '.release-notes-overview > li.accordion-item.is-active', 0
      assert_select '.release-notes-unread', 0
    end

    test 'the index records the newest version of every module as shown' do
      seen_versions!(DataCycleCore::ReleaseNotes::PROJECT_SLUG => '0.8.0')

      get release_notes_path

      assert_equal DataCycleCore::ReleaseNotes.newest_versions, seen_versions
    end

    test 'a module page records that module alone as shown' do
      core = DataCycleCore::Engine.root.basename.to_s
      @user.update_column(:additional_attributes, { 'terms_conditions_at' => '2026-01-01T00:00:00+01:00' })
      seen_versions!(core => '0.1.0')

      get release_notes_module_path(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_equal({ core => '0.1.0', DataCycleCore::ReleaseNotes::PROJECT_SLUG => '1.0.0' }, seen_versions)
      assert_equal '2026-01-01T00:00:00+01:00', @user.additional_attributes['terms_conditions_at'], 'UserRegistrationCheck asks for consent again without it'
    end

    test 'the menu marks the release notes while a module has a release not shown' do
      get release_notes_module_path(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_response :success
      assert_select 'button.show-sidebar .user-initials .release-notes-unread-dot', 1, 'core is still unread'
      assert_select '.release-notes-link .link-badge', text: 'Neu'
    end

    test 'the page that shows the last unread releases clears the menu mark' do
      get release_notes_path

      assert_response :success
      assert_select '.release-notes-unread-dot', 0
      assert_select '.release-notes-link .link-badge', 0
    end

    test 'a module that fails to parse costs every other page only the menu mark' do
      DataCycleCore::ReleaseNotes.stub(:newest_versions, -> { raise Encoding::CompatibilityError, 'invalid byte sequence in UTF-8' }) do
        get docs_path
      end

      assert_response :success
      assert_select 'button.show-sidebar', 1
      assert_select '.release-notes-unread-dot', 0
      assert_select '.release-notes-link .link-badge', 0
    end

    test 'anything but a map stored for the release notes counts as nothing shown' do
      @user.update_column(:additional_attributes, { DataCycleCore::ReleaseNotes::SeenVersions::KEY => ['x'] })

      get release_notes_path

      assert_response :success
      assert_equal DataCycleCore::ReleaseNotes.newest_versions, seen_versions
    end

    test 'a release heading shows its version, then its date spelled out' do
      get release_notes_module_path(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_response :success
      assert_select '.release-notes-release > .accordion-title .release-notes-date', text: I18n.l(Date.new(2026, 1, 1), format: :long, locale: :de).strip
    end

    test 'a highlight shows its audience and category beside its title' do
      get release_notes_module_path(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_response :success
      assert_select '.release-notes-highlights > .release-notes-highlight > h4 > .release-notes-label', text: 'Redaktion · KI'
      assert_select 'h4 + p', text: 'Was das Highlight bringt.'
      assert_select 'h4 + p em', 0
      assert_select '.release-notes-highlights h3', 0, 'the box ends where the next section starts'
    end

    test 'an entry shows its type as a badge, its category as a label before its text' do
      get release_notes_module_path(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_response :success
      assert_select 'li > .release-notes-type.release-notes-type--new', text: 'Neu'
      assert_select 'li > .release-notes-type.release-notes-type--changed', text: 'Geändert'
      assert_select 'li > .release-notes-type + .release-notes-entry > .release-notes-label:first-child', text: 'Oberfläche'
      assert_select 'li > .release-notes-entry', text: /\AOberfläche Ein Eintrag mit einem ERB-Tag/
      assert_no_match(/\(Oberfläche\):/, response.body)
      assert_select 'li', text: 'Ein älterer Eintrag.'
    end

    test 'the security section shows the areas it names as tags' do
      get release_notes_module_path(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_response :success
      assert_equal ['Externe Links', 'Anmeldung'], css_select('ul.release-notes-areas > li').map(&:text)
      assert_select 'ul.release-notes-areas', 1, 'the lists of the other sections stay lists'
    end

    test 'an unknown module is not found' do
      get release_notes_module_path('does-not-exist')

      assert_response :not_found
    end

    # RELEASE_NOTES.md is written by an LLM from commit subjects, so a stray `<%` must reach the
    # page as text - only *.md.erb under /docs is a template (DataCycleCore::StaticController).
    test 'an ERB tag in the notes renders literally' do
      get release_notes_module_path(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_response :success
      assert_select 'main code', text: '<%= 1 + 1 %>'
    end

    private

    def seen_versions!(versions)
      @user.update_column(:additional_attributes, (@user.additional_attributes || {}).merge(DataCycleCore::ReleaseNotes::SeenVersions::KEY => versions))
    end

    def seen_versions
      @user.reload.additional_attributes[DataCycleCore::ReleaseNotes::SeenVersions::KEY]
    end
  end
end
