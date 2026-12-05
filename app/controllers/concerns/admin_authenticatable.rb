# frozen_string_literal: true

module AdminAuthenticatable
  extend ActiveSupport::Concern

  included do
    before_action :authenticate_admin!
  end

  private

  def authenticate_admin!
    username = ENV["ADMIN_USERNAME"].presence || (Rails.env.local? ? "admin" : nil)
    password = ENV["ADMIN_PASSWORD"].presence || (Rails.env.local? ? "admin" : nil)

    if username.blank? || password.blank?
      render plain: "Admin credentials are not configured (ADMIN_USERNAME / ADMIN_PASSWORD).", status: :service_unavailable
      return
    end

    authenticate_or_request_with_http_basic("Problem reports") do |user, pass|
      ActiveSupport::SecurityUtils.secure_compare(user.to_s, username) &&
        ActiveSupport::SecurityUtils.secure_compare(pass.to_s, password)
    end
  end
end
