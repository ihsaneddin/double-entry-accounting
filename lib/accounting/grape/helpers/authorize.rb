# frozen_string_literal: true

module Accounting
  module Grape
    module Helpers
      module Authorize
        def self.included(base)
          base.include ::Plugins::Grape::Concerns::Authorize
          base.helpers HelperMethods
        end

        module HelperMethods
          def skip_authorization?
            authorized_action.present? || super
          end

          def authorize!(action, subject)
            raise ::Plugins::Errors::ApiAuthorizationError unless instance_exec(action, subject, &api_config.authorize)
            true
          end
        end
      end
    end
  end
end
