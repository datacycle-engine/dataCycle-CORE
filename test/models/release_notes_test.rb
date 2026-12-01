# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ReleaseNotesModelTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'a module describes itself through its markdown headings' do
      notes = DataCycleCore::ReleaseNotes.find(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_equal 'Test-Projekt', notes.title
      assert_equal '1.0.0', notes.version, 'the release date on the heading is not part of the version'
    end

    test 'each release is a section of its own, newest first, its heading apart from its body' do
      notes = DataCycleCore::ReleaseNotes.find(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_equal ['1.0.0 - 2026-01-01', '0.9.0 - 2025-12-01', '0.8.0 - 2025-11-01'], notes.releases.map(&:heading)
      assert_equal ['1.0.0', '0.9.0', '0.8.0'], notes.releases.map(&:version)
      assert_equal Date.new(2026, 1, 1), notes.releases.first.date
      assert_includes notes.releases.second.html, '<li>Ein älterer Eintrag.</li>'
      assert_not_includes notes.releases.first.html, 'älterer', 'a release body ends at the next version heading'
      assert_no_match(/<h[12]/, notes.releases.map(&:html).join, 'the page renders the title and the version headings itself')
    end

    test 'the host project is listed first, core under its directory name' do
      slugs = DataCycleCore::ReleaseNotes.all.map(&:slug)

      assert_equal DataCycleCore::ReleaseNotes::PROJECT_SLUG, slugs.first
      # data-cycle-core where a host vendors it, datacycle-core in core's own CI checkout
      assert_includes slugs, DataCycleCore::Engine.root.basename.to_s
    end

    test 'the host project and core come first, then schemas, features and connectors, each by title' do
      Dir.mktmpdir do |dir|
        engines = {
          'datacycle-connector-toursprung' => 'dataCycle CONNECTOR Toursprung',
          'datacycle-alloy-adapter' => 'dataCycle Alloy Adapter',
          'datacycle-connector-dc-sync' => 'dataCycle CONNECTOR dC Sync',
          'datacycle-connector-oeko-modellregion' => 'dataCycle CONNECTOR Öko-Modellregionen',
          'datacycle-feature-translate' => 'dataCycle FEATURE Translate',
          'datacycle-schema-vcloud' => 'dataCycle SCHEMA vCloud'
        }.map do |name, title|
          Pathname.new(dir).join(name).tap do |root|
            root.mkpath
            root.join('RELEASE_NOTES.md').write("# #{title}\n")
          end
        end

        slugs = DataCycleCore.stub(:root_paths, [DataCycleCore::Engine.root, *engines, Rails.root]) do
          DataCycleCore::ReleaseNotes.all.map(&:slug)
        end

        assert_equal [
          DataCycleCore::ReleaseNotes::PROJECT_SLUG,
          DataCycleCore::Engine.root.basename.to_s,
          'datacycle-schema-vcloud',
          'datacycle-feature-translate',
          'datacycle-connector-dc-sync',
          'datacycle-connector-oeko-modellregion',
          'datacycle-connector-toursprung',
          'datacycle-alloy-adapter'
        ], slugs
      end
    end

    test 'emphasis that runs on into the text is not taken for a highlight label' do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'RELEASE_NOTES.md'), "# X\n\n## 1.0.0 - 2026-01-01\n\n#### Titel\n\n_Redaktion · KI_ sind gemeint.\n")
        html = DataCycleCore::ReleaseNotes.new(root: Pathname.new(dir)).releases.first.html

        assert_not_includes html, 'release-notes-label'
        assert_includes html, '<em>Redaktion · KI</em> sind gemeint.'
      end
    end

    test 'a release heading without a date keeps its version and has no date' do
      release = DataCycleCore::ReleaseNotes::Release.new(heading: '1.0.0', html: '')

      assert_equal '1.0.0', release.version
      assert_nil release.date
    end

    test 'the releases since a version are those listed above it' do
      notes = DataCycleCore::ReleaseNotes.find(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_equal ['1.0.0', '0.9.0'], notes.releases_since('0.8.0').map(&:version)
      assert_empty notes.releases_since('1.0.0'), 'nothing is new once the newest version was shown'
    end

    test 'the releases since a version not listed are the newest alone' do
      notes = DataCycleCore::ReleaseNotes.find(DataCycleCore::ReleaseNotes::PROJECT_SLUG)

      assert_equal ['1.0.0'], notes.releases_since(nil).map(&:version), 'a module never shown'
      assert_equal ['1.0.0'], notes.releases_since('1.1.0').map(&:version), 'a version a rolled-back deploy took out of the file'
    end

    test 'the newest versions name each module by its slug' do
      core = DataCycleCore::Engine.root.basename.to_s

      assert_equal '1.0.0', DataCycleCore::ReleaseNotes.newest_versions[DataCycleCore::ReleaseNotes::PROJECT_SLUG]
      assert_equal DataCycleCore::ReleaseNotes.find(core).version, DataCycleCore::ReleaseNotes.newest_versions[core]
    end

    test 'a root without RELEASE_NOTES.md is not listed' do
      assert_nil DataCycleCore::ReleaseNotes.find('datacycle-schema-base')
    end

    # The file the release-notes generator writes on a first release, byte for byte: its own
    # test/release_notes_generator_test.rb pins the same one, so a change to the shape goes to both.
    test 'what the release-notes generator writes is read back as title, version and release' do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'RELEASE_NOTES.md'), "# dataCycle CORE\n\n## 26.08.01 - 2026-08-01\n\n### Neu\n\n- Etwas Neues.\n")
        notes = DataCycleCore::ReleaseNotes.new(root: Pathname.new(dir))

        assert_equal 'dataCycle CORE', notes.title
        assert_equal '26.08.01', notes.version
        assert_equal ['26.08.01 - 2026-08-01'], notes.releases.map(&:heading)
        assert_includes notes.releases.first.html, '<li>Etwas Neues.</li>'
        assert_not_includes notes.releases.first.html, '<h1', 'the title is rendered by the page, not by the notes'
      end
    end
  end
end
