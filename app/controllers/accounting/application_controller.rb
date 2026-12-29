# frozen_string_literal: true

module Accounting
  class ApplicationController < ::Accounting.config.controllers.base_class.constantize
    include ::Accounting::Controllers::Concerns::QueryParams

    use_plugins_controllers(::Accounting.config.api)
    resource_context "accounting"
    should_paginate? do
      config = api_config.pagination.config
      (config.page_param(params).present? || config.per_page_param(params).present?) && config.paginator.present?
    end
    layout ::Accounting.config.controllers.layout

    rescue_from ::Plugins::Errors::AuthenticationError do
      head :unauthorized
    end
    rescue_from ::Plugins::Errors::AuthorizationError do
      head current_user ? :not_found : :unauthorized
    end
    rescue_from ActiveRecord::RecordNotFound do
      head :not_found
    end

    def index
      respond_to do |format|
        format.html
        format.json { present records, current_user: current_user, resource_context: resource_context }
      end
    end

    def show
      respond_to do |format|
        format.html
        format.json { present record, current_user: current_user, resource_context: resource_context }
      end
    end
  end
end
