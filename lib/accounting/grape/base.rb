# frozen_string_literal: true

require "grape"

module Accounting
  module Grape
    class Base < ::Grape::API
      use_plugins_grape(::Accounting.config.grape_api)
      include ::Accounting::Grape::Helpers
      include ::Accounting::Grape::Helpers::QueryParams
      include ::Accounting::Grape::Helpers::Authorize
      format :json
      resource_context "accounting"
      should_paginate? do
        config = class_context.api_config.pagination.config
        (config.page_param(params).present? || config.per_page_param(params).present?) && config.paginator.present?
      end

      rescue_from ::Plugins::Errors::ApiAuthenticationError do
        error!({error: "Unauthorized"}, 401)
      end
      rescue_from ActiveRecord::RecordNotFound, ::Plugins::Errors::ApiAuthorizationError do
        error!({error: "Not found"}, 404)
      end

      def self.draw(opts = {}, &block)
        api = duplicate(self)
        api.prefix(api_config.prefix) if api_config.prefix
        api.class_exec(&block) if block
        selection = api.default_query_scope
        if (books = opts.fetch(:books, true))
          api.mount Book::Base.draw(books.is_a?(Hash) ? opts.merge(books) : opts) {
            default_query_scope(&selection) if selection
          }
        end
        if opts[:entities]
          api.mount Entity::Base.draw(opts[:entities].is_a?(Hash) ? opts[:entities] : {}) {
            default_query_scope(&selection) if selection
          }
        end
        if opts[:consumers]
          api.mount Consumer::Base.draw(opts[:consumers].is_a?(Hash) ? opts[:consumers] : {}) {
            default_query_scope(&selection) if selection
          }
        end
        if opts[:references]
          api.mount Reference::Base.draw(opts[:references].is_a?(Hash) ? opts[:references] : {}) {
            default_query_scope(&selection) if selection
          }
        end
        if opts[:amount_references]
          api.mount AmountReference::Base.draw(opts[:amount_references].is_a?(Hash) ? opts[:amount_references] : {}) {
            default_query_scope(&selection) if selection
          }
        end
        if opts[:attachables]
          api.mount Attachable::Base.draw(opts[:attachables].is_a?(Hash) ? opts[:attachables] : {}) {
            default_query_scope(&selection) if selection
          }
        end
        if opts[:attachment_targets]
          api.mount AttachmentTarget::Base.draw(opts[:attachment_targets].is_a?(Hash) ? opts[:attachment_targets] : {}) {
            default_query_scope(&selection) if selection
          }
        end
        api
      end
    end
  end
end
