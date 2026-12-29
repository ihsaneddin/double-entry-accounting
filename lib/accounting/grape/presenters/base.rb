# frozen_string_literal: true

require "grape-entity"

module Accounting
  module Grape
    module Presenters
      class Base < ::Grape::Entity
        def current_user
          locals[:current_user]
        end

        def locals
          options[:locals] || {}
        end
      end
    end
  end
end
