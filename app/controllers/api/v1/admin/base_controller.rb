module Api
  module V1
    module Admin
      # Read-only admin API. Bearer token auth (hashed api_tokens), admin only, no session/CSRF.
      class BaseController < ActionController::API
        include ActionController::HttpAuthentication::Token::ControllerMethods
        include Pagy::Backend

        MAX_PER_PAGE = 100

        before_action :authenticate_token!
        rate_limit to: 300, within: 1.minute, by: -> { @api_token&.id || request.remote_ip },
                   store: Rails.configuration.x.rate_limit_store,
                   with: -> { render_error(:too_many_requests, "rate_limited", "Too many requests") }

        rescue_from ActiveRecord::RecordNotFound do
          render_error(:not_found, "not_found", "Not found")
        end
        rescue_from ActionController::BadRequest, ArgumentError do |e|
          render_error(:unprocessable_entity, "invalid_parameter", e.message)
        end

        private
          def authenticate_token!
            plain = authenticate_with_http_token { |token, _options| token }
            @api_token = ApiToken.includes(:user).authenticate(plain)
            return render_error(:unauthorized, "unauthorized", "Missing, invalid, revoked or expired token") unless @api_token
            return render_error(:forbidden, "forbidden", "Token does not belong to an admin") unless @api_token.user.admin?

            @api_token.update_column(:last_used_at, Time.current)
          end

          def render_error(status, code, message)
            render json: { error: { code: code, message: message } }, status: status
          end

          # Pagy pagination plus RFC 8288 Link headers. Sets @pagy for the jbuilder `meta` partial.
          def paginate(scope)
            per_page = params[:per_page].presence&.to_i&.clamp(1, MAX_PER_PAGE) || 25
            @pagy, records = pagy(scope, limit: per_page)
            response.headers["Link"] = link_header if link_header.present?
            records
          end

          def link_header
            links = { "first" => 1, "prev" => @pagy.prev, "next" => @pagy.next, "last" => @pagy.last }.compact
            links.map do |rel, page|
              %(<#{request.base_url}#{request.path}?#{request.query_parameters.merge("page" => page).to_query}>; rel="#{rel}")
            end.join(", ")
          end

          def time_param(name)
            value = params[name]
            return nil if value.blank?

            Time.iso8601(value)
          rescue ArgumentError
            raise ArgumentError, "#{name} must be an ISO 8601 time"
          end
      end
    end
  end
end
