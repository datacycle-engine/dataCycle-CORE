# frozen_string_literal: true

module DataCycleCore
  module Api
    module V4
      class UsersController < ::DataCycleCore::Api::V4::ContentsController
        include DataCycleCore::UserGroupAssignmentGuard

        # ErrorHandler answers a missing permission with 401, which the portal takes for a token to renew;
        # 403 tells it that a new token changes nothing, as on the AI cockpit's tiles. Development raises,
        # as ErrorHandler leaves it.
        rescue_from CanCan::AccessDenied, with: :refuse_access unless Rails.env.development?

        before_action :prepare_url_parameters
        before_action :init_user_api_feature, except: :index
        helper 'data_cycle_core/email'

        def permitted_params
          @permitted_params ||= params.permit(*permitted_parameter_keys)
        end

        def index
          @user_data = current_user
          @watch_lists = DataCycleCore::WatchList.accessible_by(current_ability).without_my_selection
          @stored_filter = DataCycleCore::StoredFilter.accessible_by(current_ability, :api).named
        end

        def show
          @user = DataCycleCore::User.find(params[:id])
          authorize! :show, @user

          @user.user_api_feature = @user_api_feature

          render json: @user.as_user_api_json.deep_transform_keys { |k| k.camelize(:lower) }
        end

        # Finds the account holding an address among the users the caller may show: an address
        # outside them reads as unknown, so the search reveals no account the caller could not
        # already open by id.
        def search
          email = params[:email].to_s.strip.downcase
          return render_api_error(:bad_request, 'email is required') if email.blank?

          @users = DataCycleCore::User.accessible_by(current_ability, :show).where(email:)
          @users.each { |user| user.user_api_feature = @user_api_feature }

          render json: @users.map(&:as_user_api_json)
        end

        # Admins create users through :create_user on their own account (admin.yml's user_actions) and take
        # the account over: they set its password, and the answer carries a token that signs in as it. A
        # member of a user group that grants user_api_create_user (common.yml) creates one for somebody else,
        # through :create on :user_api_users: a request with a password is refused, the account gets no rank
        # above the member's own, and the answer no token. Its owner sets a password through the mail
        # #invite_to_set_password sends, or signs in through single sign-on. The KI-Plattform's portal,
        # signed in with the user's OAuth token (AiCockpitAccessTokenStrategy), creates users only the second
        # way, whatever the caller's role.
        def create
          takes_over = !DataCycleCore::AiCockpitAccessTokenStrategy.authenticated?(request) && can?(:create_user, current_user)
          authorize! :create, :user_api_users unless takes_over
          return render(json: { errors: { password: ['PASSWORD_NOT_ALLOWED'] } }, status: :unprocessable_content) unless takes_over || params[:password].blank?

          @user = DataCycleCore::User.new(sign_up_params.merge(creator: current_user))
          leave_password_to_owner(@user) unless takes_over
          @user.user_api_feature = @user_api_feature
          @user.user_api_feature.user = @user
          @user.role = @user.user_api_feature.allowed_role!(role_params[:rank])
          raise DataCycleCore::Error::Api::UserApiRankError, 'RANK_NOT_ALLOWED' unless takes_over || within_own_rank?(@user.role)

          @user.user_groups = @user.user_api_feature.default_user_groups if @user.user_groups.none?
          @user.jti = SecureRandom.uuid
          @user.attributes = layout_params

          if @user.save
            @user.user_api_feature.notify_users if @user.user_api_feature.new_user_notification?
            invite_to_set_password(@user) unless takes_over

            json = @user.as_user_api_json
            json = json.merge(@user.generate_user_token.to_h) if takes_over
            render json: json.deep_transform_keys { |k| k.to_s.camelize(:lower) }, status: :created
          else
            render json: { errors: @user.errors }, status: :unprocessable_content
          end
        rescue DataCycleCore::Error::Api::UserApiRankError => e
          render(json: { errors: { rank: [e.message] } }, status: :unprocessable_content)
        end

        def update
          authorize! :update, current_user
          authorize_user_group_assignment!(current_user, user_params)

          assign_user_api_attributes(current_user)

          if current_user.save
            render json: current_user.as_user_api_json.merge(current_user.generate_user_token.to_h), status: :ok
          else
            render json: { errors: current_user.errors }, status: :unprocessable_content
          end
        end

        # Updates the user named by :id, for any caller holding :update on that user - e.g. a
        # service token, granted through Segments::UsersByUserGroupAndApiToken. #update only ever
        # writes the caller's own account.
        #
        # It deliberately answers without a user token, where #update returns one for the account
        # it just wrote: handing the caller a token for somebody else's account would turn
        # :update on a user into a sign in as that user.
        def update_by_id
          @user = DataCycleCore::User.find(params[:id])
          authorize! :update, @user
          authorize_user_group_assignment!(@user, user_params)

          assign_user_api_attributes(@user)

          if @user.save
            render json: @user.as_user_api_json.deep_transform_keys { |k| k.to_s.camelize(:lower) }, status: :ok
          else
            render json: { errors: @user.errors }, status: :unprocessable_content
          end
        end

        def password
          authorize! :reset_password, :user_api

          user = DataCycleCore::User.find_by!(email: password_params[:email])
          user.user_api_feature = @user_api_feature
          user.attributes = layout_params

          user.send_reset_password_instructions
        end

        def resend_confirmation
          authorize! :confirm, :user_api

          user = DataCycleCore::User.find_by!(email: password_params[:email])
          user.user_api_feature = @user_api_feature
          user.attributes = layout_params
          user.resend_confirmation_instructions if DataCycleCore::User.reconfirmable

          if user.errors.present?
            render json: { errors: user.errors }, status: :unprocessable_content
          else
            head :ok
          end
        end

        def change_password
          authorize! :reset_password, :user_api

          user = User.reset_password_by_token(password_params.slice(:password, :reset_password_token))
          user.user_api_feature = @user_api_feature

          if user.errors.present?
            render json: { errors: user.errors }, status: :unprocessable_content
          else
            render json: user.as_user_api_json.merge(user.generate_user_token.to_h), status: :ok
          end
        end

        def confirm
          authorize! :confirm, :user_api

          user = User.confirm_by_token(password_params[:confirmation_token])
          user.user_api_feature = @user_api_feature

          if user.errors.present?
            render json: { errors: user.errors }, status: :unprocessable_content
          else
            head :ok
          end
        end

        private

        def layout_params
          layout_hash = params
            .permit(:mailerLayout, :viewerLayout, :redirectUrl, :forwardToUrl).to_h
            .deep_transform_keys(&:underscore)
            .with_indifferent_access

          helpers.layout_params(sanitize_redirect_urls(layout_hash), @user_api_feature&.current_issuer)
        end

        def password_params
          params
            .permit(:email, :mailerLayout, :viewerLayout, :redirectUrl, :password, :passwordConfirmation, :resetPasswordToken, :confirmationToken, :forwardToUrl).to_h
            .deep_transform_keys(&:underscore)
            .with_indifferent_access
        end

        # drop caller-supplied redirect/forward URLs that are not on the configured
        # allowlist so they never reach the mail workflow or post-reset redirect.
        # layout_params is the only path that assigns these onto the user.
        def sanitize_redirect_urls(hash)
          [:redirect_url, :forward_to_url].each do |key|
            hash[key] = nil if hash[key].present? && !@user_api_feature&.allowed_redirect_url?(hash[key])
          end

          hash
        end

        def user_params
          @user_api_feature.parsed_user_params(params)
        end

        def sign_up_params
          DataCycleCore::Feature::UserRegistration.restrict_to_offered_user_groups(user_params)
        end

        # additional_attributes is merged rather than assigned, so a request that sends only some
        # of its keys leaves the rest in place
        def assign_user_api_attributes(user)
          user.user_api_feature = @user_api_feature
          user.attributes = user_params.except(:additional_attributes)
          (user.additional_attributes ||= {}).merge!(user_params[:additional_attributes] || {})
          user.attributes = layout_params
        end

        def role_params
          params.permit(:rank)
        end

        # the rule DataCycleCore::UsersController#authorize_role_assignment! applies to the user form; a rank
        # no role holds counts as above, since User#set_default_role would pick the role, e.g. the user
        # registration's default
        def within_own_rank?(role)
          role.present? && role.rank.to_i <= current_user.role.rank.to_i
        end

        # Nobody knows the random password, only the address receives the mail of #invite_to_set_password,
        # and single sign-on vouches for the address itself, so where UserConfirmation is on, the account
        # starts confirmed rather than getting a confirmation mail on top.
        def leave_password_to_owner(user)
          user.password = Devise.friendly_token
          user.skip_confirmation! if user.confirmable?
        end

        # User#invite_to_set_password in the user API's words (devise.mailer.set_password_instructions.user_api),
        # unless the request's mailerLayout or issuer has words of its own
        def invite_to_set_password(user)
          user.template_namespaces = [*user.template_namespaces, 'user_api']
          user.invite_to_set_password
        end

        def refuse_access(exception)
          return forbidden(exception) if DataCycleCore::AiCockpitAccessTokenStrategy.authenticated?(request)

          unauthorized(exception)
        end

        def init_user_api_feature
          raise CanCan::AccessDenied, 'UserApi feature not activated' unless DataCycleCore::Feature::UserApi.enabled?

          @user_api_feature = DataCycleCore::Feature::UserApi.new(request.env['data_cycle.feature.user_api.issuer'])
        end
      end
    end
  end
end
