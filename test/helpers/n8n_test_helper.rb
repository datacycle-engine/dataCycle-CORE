# frozen_string_literal: true

module DataCycleCore
  module N8nTestHelper
    # what n8n sets as its session cookie: a JWT that names the n8n user, signed with n8n's own key
    def n8n_token(n8n_user_id)
      JWT.encode({ 'id' => n8n_user_id, 'exp' => 1.day.from_now.to_i }, 'n8n-signing-key', 'HS256')
    end
  end
end
