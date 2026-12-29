# frozen_string_literal: true

module Accounting
  module Subscribers
    class AmountSubscriber
      include ::Plugins::Models::Concerns::Eventable::SubscribesToEvents

      event_object_is_a "Accounting::Amount"

      %i[created updated saved destroyed].each do |event_name|
        on_event event_name, handler: event_name, bus: :accounting_amount

        define_method(event_name) do |event|
          amount = event[:object]
          accounting_entity_event_callback(event_name, event[:accounting_entity], amount)
          accounting_reference_event_callback(event_name, event[:accounting_reference], amount)
          accounting_amount_reference_event_callback(event_name, event[:accounting_amount_reference], amount)
        end
      end

      protected

      def accounting_entity_event_callback(callback, owner, amount)
        return unless owner&.accounting_entity?

        owner.accounting_entity_config.events.amount.public_send(callback, amount)
      end

      def accounting_amount_reference_event_callback(callback, reference, amount)
        return unless reference&.accounting_amount_reference?

        reference.accounting_amount_reference_config.events.amount.public_send(callback, amount)
      end

      def accounting_reference_event_callback(callback, reference, amount)
        return unless reference&.accounting_reference?

        reference.accounting_reference_config.events.amount.public_send(callback, amount)
      end
    end
  end
end
