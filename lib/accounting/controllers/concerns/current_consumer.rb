# frozen_string_literal: true

module Accounting
  module Controllers
    module Concerns
      module CurrentConsumer
        extend ActiveSupport::Concern

        included do
          helper_method :current_consumer, :consumer_class, :consumer_type, :consumer_id
        end

        def current_consumer
          @current_consumer ||= begin
            record = consumer_class.accounting_statement_consumer_config.api.finder(consumer_id)
            raise ActiveRecord::RecordNotFound unless record.is_a?(consumer_class) && record.persisted?

            record
          end
        end

        def consumer_class
          @consumer_class ||= begin
            matches = ::Accounting::Models::Decorators::AccountingStatementConsumer.registered_classes.select do |klass|
              next if klass.abstract_class?

              config = klass.accounting_statement_consumer_config
              config.api.enabled && [config.type, config.api.path].compact.any? do |identifier|
                identifier.to_s.singularize == consumer_type.to_s.singularize
              end
            end
            matches.one? ? matches.first : raise(ActiveRecord::RecordNotFound)
          end
        end

        def consumer_type
          params[:consumer_type]
        end

        def consumer_id
          params[:consumer_id]
        end
      end
    end
  end
end
