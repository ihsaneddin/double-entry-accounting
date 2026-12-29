# frozen_string_literal: true

module Accounting
  module Subscribers
    class BookSubscriber
      include ::Plugins::Models::Concerns::Eventable::SubscribesToEvents

      event_object_is_a "Accounting::Book"

      on_event :created, handler: :created, bus: :accounting_book
      on_event :updated, handler: :updated, bus: :accounting_book
      on_event :saved, handler: :saved, bus: :accounting_book
      on_event :destroyed, handler: :destroyed, bus: :accounting_book

      %i[created updated saved destroyed].each do |event_name|
        define_method(event_name) do |event|
          book_event_callback(event_name, event[:accounting_entity], event[:object])
        end
      end

      protected

      def book_event_callback(callback, owner, book)
        return unless owner&.accounting_entity?

        owner.accounting_entity_config.events.book.public_send(callback, book)
      end
    end
  end
end
