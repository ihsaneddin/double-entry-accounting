# frozen_string_literal: true

module Accounting
  module Controllers
    module Concerns
      module CurrentAmountReference
        extend ActiveSupport::Concern

        included do
          helper_method :current_amount_reference, :amount_reference_class, :amount_reference_type, :amount_reference_id
        end

        def current_amount_reference
          @current_amount_reference ||= begin
            record = amount_reference_class.accounting_amount_reference_config.api.finder(amount_reference_id)
            raise ActiveRecord::RecordNotFound unless record.is_a?(amount_reference_class) && record.persisted?

            record
          end
        end

        def amount_reference_class
          @amount_reference_class ||= begin
            matches = ::Accounting::Models::Decorators::AccountingAmountReference.registered_classes.select do |klass|
              next if klass.abstract_class?

              config = klass.accounting_amount_reference_config
              config.api.enabled && [config.type, config.api.path].compact.any? do |identifier|
                identifier.to_s.singularize == amount_reference_type.to_s.singularize
              end
            end
            matches.one? ? matches.first : raise(ActiveRecord::RecordNotFound)
          end
        end

        def amount_reference_type
          params[:amount_reference_type]
        end

        def amount_reference_id
          params[:amount_reference_id]
        end
      end
    end
  end
end
