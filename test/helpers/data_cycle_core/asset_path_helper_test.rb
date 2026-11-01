# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class AssetPathHelperTest < ActionView::TestCase
    include ViteRails::TagHelpers
    include DataCycleCore::AssetPathHelper

    test 'dc_image_path returns nil for a blank filename' do
      assert_nil dc_image_path('')
      assert_nil dc_image_path(nil)
    end

    test 'dc_image_url returns nil for a blank filename' do
      assert_nil dc_image_url('')
      assert_nil dc_image_url(nil)
    end

    test 'dc_vite_asset_url returns nil for a blank asset path' do
      assert_nil dc_vite_asset_url('')
      assert_nil dc_vite_asset_url(nil)
    end

    test 'dc_background_image_style returns nil when no background images are configured' do
      DataCycleCore.stub(:logo, {}) do
        assert_nil dc_background_image_style
      end
    end

    test 'dc_background_image_style defaults the background position to center center' do
      DataCycleCore.stub(:logo, { 'background_images' => ['dc-bg.png'] }) do
        stub(:dc_image_path, '/images/dc-bg.png') do
          style = dc_background_image_style

          assert_includes style, "--dc-background-image-url: url('/images/dc-bg.png');"
          assert_includes style, '--dc-background-image-position: center center;'
        end
      end
    end

    test 'dc_background_image_style uses the configured background position' do
      DataCycleCore.stub(:logo, { 'background_images' => ['dc-bg.png'], 'background_position' => 'center bottom' }) do
        stub(:dc_image_path, '/images/dc-bg.png') do
          assert_includes dc_background_image_style, '--dc-background-image-position: center bottom;'
        end
      end
    end

    test 'dc_vite_entry_name resolves an asset only a datacycle-* gem ships to that gem' do
      with_vite_project('vendor/gems/datacycle-test/app/assets/images/gem.svg') do
        assert_equal '/vendor/gems/datacycle-test/app/assets/images/gem.svg', dc_vite_entry_name('images/gem.svg')
      end
    end

    test 'dc_vite_entry_name prefers the host over a datacycle-* gem' do
      with_vite_project('app/assets/images/shared.svg', 'vendor/gems/datacycle-test/app/assets/images/shared.svg') do
        assert_equal 'images/shared.svg', dc_vite_entry_name('images/shared.svg')
      end
    end

    test 'dc_vite_entry_name falls back to core when no datacycle-* gem ships the asset' do
      with_vite_project do
        assert_equal '/vendor/gems/data-cycle-core/app/assets/images/dc-logo.svg', dc_vite_entry_name('images/dc-logo.svg')
      end
    end

    test 'dc_vite_entry_name resolves only images from a datacycle-* gem' do
      with_vite_project('vendor/gems/datacycle-test/app/assets/entrypoints/gem.js') do
        assert_equal '/vendor/gems/data-cycle-core/app/assets/entrypoints/gem.js', dc_vite_entry_name('entrypoints/gem.js')
      end
    end

    test 'dc_vite_entry_name resolves a datacycle-* gem asset when the manifest has no host entry for it' do
      manifest = Minitest::Mock.new
      manifest.expect(:lookup, nil, ['images/gem.svg'])

      with_vite_project('vendor/gems/datacycle-test/app/assets/images/gem.svg', dev_server: false) do
        stub(:vite_manifest, manifest) do
          assert_equal '/vendor/gems/datacycle-test/app/assets/images/gem.svg', dc_vite_entry_name('images/gem.svg')
        end
      end

      manifest.verify
    end

    private

    # Points ViteRuby at a throwaway project root that holds +files+ (paths relative to it).
    def with_vite_project(*files, dev_server: true, &)
      Dir.mktmpdir do |dir|
        root = Pathname.new(dir)
        files.each do |file|
          FileUtils.mkdir_p(root.join(file).dirname)
          FileUtils.touch(root.join(file))
        end

        ViteRuby.instance.stub(:dev_server_running?, dev_server) do
          ViteRuby.config.stub(:root, root) do
            ViteRuby.config.stub(:vite_root_dir, root.join('app', 'assets'), &)
          end
        end
      end
    end
  end
end
