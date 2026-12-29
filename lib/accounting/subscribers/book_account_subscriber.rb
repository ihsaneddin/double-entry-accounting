# frozen_string_literal: true

module Accounting
  module Subscribers
    class BookAccountSubscriber
      include ::Plugins::Models::Concerns::Eventable::SubscribesToEvents

      event_object_is_a "Accounting::BookAccount"

      %i[created updated saved destroyed].each do |event_name|
        on_event event_name, handler: event_name, bus: :accounting_book_account

        define_method(event_name) do |event|
          book_account = event[:object]
          accounting_entity_event_callback(event_name, event[:accounting_entity], book_account)
        end
      end

      protected

      def accounting_entity_event_callback(callback, owner, book_account)
        return unless owner&.accounting_entity?

        owner.accounting_entity_config.events.book_account.public_send(callback, book_account)
      end
    end
  end
end
