# frozen_string_literal: true

module Accounting
  module Subscribers
    class EntrySubscriber
      include ::Plugins::Models::Concerns::Eventable::SubscribesToEvents

      event_object_is_a "Accounting::Entry"

      on_event :created, handler: :created, bus: :accounting_entry
      on_event :updated, handler: :updated, bus: :accounting_entry
      on_event :saved, handler: :saved, bus: :accounting_entry
      on_event :destroyed, handler: :destroyed, bus: :accounting_entry

      %i[created updated saved destroyed].each do |event_name|
        define_method(event_name) do |event|
          entry = event[:object]
          accounting_entity_event_callback(event_name, event[:accounting_entity], entry)
          accounting_reference_event_callback(event_name, event[:accounting_reference], entry)
        end
      end

      protected

      def accounting_entity_event_callback(callback, owner, entry)
        return unless owner&.accounting_entity?

        owner.accounting_entity_config.events.entry.public_send(callback, entry)
      end

      def accounting_reference_event_callback(callback, reference, entry)
        return unless reference&.accounting_reference?

        reference.accounting_reference_config.events.entry.public_send(callback, entry)
      end
    end
  end
end
