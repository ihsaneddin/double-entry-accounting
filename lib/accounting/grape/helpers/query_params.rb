# frozen_string_literal: true

module Accounting
  module Grape
    module Helpers
      module QueryParams
        def self.included(base)
          base.helpers HelperMethods
        end

        module HelperMethods
          def search_params
            params[:search] || ""
          end

          def filter_params
            filters = params[:filter] || {}
            filters.except("s", "sorts").reject { |key, _| key.to_s.split("_").include?("generic") }
          end

          def sort_params
            params[:sort]
          end
        end
      end
    end
  end
end
