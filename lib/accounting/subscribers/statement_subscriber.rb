# frozen_string_literal: true

module Accounting
  module Subscribers
    class StatementSubscriber
      include ::Plugins::Models::Concerns::Eventable::SubscribesToEvents

      event_object_is_a "Accounting::Statement"

      %i[created updated saved destroyed].each do |event_name|
        on_event event_name, handler: event_name, bus: :accounting_statement

        define_method(event_name) do |event|
          statement = event[:object]
          accounting_entity_event_callback(event_name, event[:accounting_entity], statement)
          accounting_statement_consumer_event_callback(event_name, event[:accounting_statement_consumer], statement)
        end
      end

      protected

      def accounting_statement_consumer_event_callback(callback, consumer, statement)
        return unless consumer&.accounting_statement_consumer?

        consumer.accounting_statement_consumer_config.events.statement.public_send(callback, statement)
      end

      def accounting_entity_event_callback(callback, owner, statement)
        return unless owner&.accounting_entity?

        owner.accounting_entity_config.events.statement.public_send(callback, statement)
      end
    end
  end
end
