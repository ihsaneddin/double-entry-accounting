# frozen_string_literal: true

module Accounting
  module Controllers
    module Concerns
      module CurrentReference
        extend ActiveSupport::Concern

        included do
          helper_method :current_reference, :reference_class, :reference_type, :reference_id
        end

        def current_reference
          @current_reference ||= begin
            record = reference_class.accounting_reference_config.api.finder(reference_id)
            raise ActiveRecord::RecordNotFound unless record.is_a?(reference_class) && record.persisted?

            record
          end
        end

        def reference_class
          @reference_class ||= begin
            matches = ::Accounting::Models::Decorators::AccountingReference.registered_classes.select do |klass|
              next if klass.abstract_class?

              config = klass.accounting_reference_config
              config.api.enabled && [config.type, config.api.path].compact.any? do |identifier|
                identifier.to_s.singularize == reference_type.to_s.singularize
              end
            end
            matches.one? ? matches.first : raise(ActiveRecord::RecordNotFound)
          end
        end

        def reference_type
          params[:reference_type]
        end

        def reference_id
          params[:reference_id]
        end
      end
    end
  end
end
