# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Feature
    class AutoTranslationTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
      before(:all) do
        @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'AutoTranslationTestArtikel' })
      end

      def request_auto_translation
        post auto_translations_thing_path(@content), params: { source_locale: 'de' }, headers: { referer: thing_path(@content) }
      end

      test 'the auto translation is queued for a user with the permission' do
        sign_in(User.find_by(email: 'tester@datacycle.at'))

        assert_enqueued_with(job: DataCycleCore::AutoTranslationJob, args: [@content.id, 'de']) { request_auto_translation }
        assert_redirected_to thing_path(@content)
      end

      test 'a user without the permission queues no auto translation' do
        sign_in(User.find_by(email: 'guest@datacycle.at'))

        assert_no_enqueued_jobs(only: DataCycleCore::AutoTranslationJob) { request_auto_translation }
      end
    end
  end
end
