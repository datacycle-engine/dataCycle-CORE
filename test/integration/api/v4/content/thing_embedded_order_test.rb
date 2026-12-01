# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      module Content
        # A content_block item pushed in one locale only must keep its position there (#53520).
        class ThingEmbeddedOrderTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          before(:all) do
            @routes = Engine.routes
            @article = DataCycleCore::TestPreparations.create_content(
              template_name: 'Strukturierter Artikel',
              data_hash: { 'name' => 'Embedded order', 'content_block' => [{ 'name' => 'intro' }, { 'name' => 'image de' }, { 'name' => 'text' }] }
            )
            @intro, @image_de, @text = @article.content_block.to_a

            I18n.with_locale(:en) do
              @article.set_data_hash(
                data_hash: { 'name' => 'Embedded order en', 'content_block' => [{ 'id' => @intro.id, 'name' => 'intro en' }, { 'name' => 'image en' }, { 'id' => @text.id, 'name' => 'text en' }] },
                partial_update: true,
                prevent_history: true
              )
            end

            @image_en = I18n.with_locale(:en) { @article.reload.content_block.to_a.second }
          end

          setup do
            sign_in(User.find_by(email: 'tester@datacycle.at'))
          end

          test 'an item only en has keeps its en position in the api, next to the de one' do
            assert_equal([@intro.id, @image_de.id, @text.id], I18n.with_locale(:de) { @article.reload.content_block.pluck(:id) })
            assert_equal([@intro.id, @image_en.id, @text.id], I18n.with_locale(:en) { @article.reload.content_block.pluck(:id) })

            ['en', 'de', 'de,en'].each do |language|
              get api_v4_thing_path(id: @article.id, language:)

              assert_response :success
              assert_equal([@intro.id, @image_de.id, @image_en.id, @text.id], response.parsed_body.dig('@graph', 0, 'contentBlock').pluck('@id'), language)
            end
          end
        end
      end
    end
  end
end
