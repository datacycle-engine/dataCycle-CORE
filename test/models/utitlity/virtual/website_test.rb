# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Utility
    module Virtual
      class WebsiteTest < DataCycleCore::TestCases::ActiveSupportTestCase
        def subject
          DataCycleCore::Utility::Virtual::Website
        end

        test 'menu_relations lists the embedded properties that hold navigation elements' do
          assert_equal(['footer_menu', 'main_menu', 'submenu'], subject.menu_relations)
        end

        test 'slugified_path returns nil when the recursive query yields no path' do
          content = struct_double(id: '00000000-0000-0000-0000-000000000001')

          stub_path_query([]) do
            assert_nil(subject.slugified_path(content:))
          end
        end

        test 'slugified_path builds a slugified path from the ancestor webpages' do
          content = struct_double(id: '00000000-0000-0000-0000-000000000001')
          ancestor = struct_double(id: 'id-a', name: 'Child Page')
          relation = Class.new {
            def initialize(items) = (@items = items)
            def preload(*_args) = @items
          }.new([ancestor])

          stub_path_query([['id-a', ['id-b']]]) do
            DataCycleCore::Thing.stub(:where, relation) do
              assert_equal('/child-page', subject.slugified_path(content:))
            end
          end
        end

        test 'slugified_path follows a footer menu item to its webpage' do
          imprint = create_content('Webpage', { name: 'Imprint' })
          create_content('Website', { name: 'Site', footer_menu: [{ name: 'Imprint', linked_thing: [imprint.id] }] })

          assert_equal('/imprint', subject.slugified_path(content: imprint))
        end

        test 'slugified_path prefers the main menu over the footer menu for a page linked from both' do
          about = create_content('Webpage', { name: 'About' })
          imprint = create_content('Webpage', { name: 'Imprint' })
          create_content('Website', {
            name: 'Site',
            main_menu: [{ name: 'About', linked_thing: [about.id], submenu: [{ name: 'Imprint', linked_thing: [imprint.id] }] }],
            footer_menu: [{ name: 'Imprint', linked_thing: [imprint.id] }]
          })

          assert_equal('/about/imprint', subject.slugified_path(content: imprint))
        end

        test 'slugified_path returns nil when an ancestor lookup fails' do
          content = struct_double(id: '00000000-0000-0000-0000-000000000001')

          stub_path_query([['id-a', []]]) do
            DataCycleCore::Thing.stub(:where, ->(*) { raise ActiveRecord::RecordNotFound }) do
              assert_nil(subject.slugified_path(content:))
            end
          end
        end

        private

        # menu_relations is stubbed too: its templates scan would otherwise run through the select_all stub.
        def stub_path_query(rows, &)
          result = Struct.new(:rows) {
            def cast_values = rows
          }.new(rows)

          subject.stub(:menu_relations, []) do
            ActiveRecord::Base.connection.stub(:select_all, result, &)
          end
        end
      end
    end
  end
end
