# frozen_string_literal: true

module Accounting
  module Controllers
    module Concerns
      module QueryParams
        extend ActiveSupport::Concern

        private

        def search_params
          params[:search].presence || ""
        end

        def filter_params
          filters = params[:filter].respond_to?(:to_unsafe_h) ? params[:filter].to_unsafe_h : {}
          filters.except("s", "sorts").reject { |key, _| key.to_s.split("_").include?("generic") }
        end

        def sort_params
          params[:sort]
        end
      end
    end
  end
end
