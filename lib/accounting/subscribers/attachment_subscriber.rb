# frozen_string_literal: true

module Accounting
  module Subscribers
    class AttachmentSubscriber
      include ::Plugins::Models::Concerns::Eventable::SubscribesToEvents

      event_object_is_a "Accounting::Attachment"

      on_event :created, handler: :created, bus: :accounting_attachment
      on_event :updated, handler: :updated, bus: :accounting_attachment
      on_event :saved, handler: :saved, bus: :accounting_attachment
      on_event :destroyed, handler: :destroyed, bus: :accounting_attachment

      %i[created updated saved destroyed].each do |event_name|
        define_method(event_name) do |event|
          attachment_event_callback(event_name, event[:accounting_attachable], event[:object])
        end
      end

      protected

      def attachment_event_callback(callback, owner, attachment)
        return unless owner&.accounting_attachable?

        owner.accounting_attachable_config.events.attachment.public_send(callback, attachment)
      end
    end
  end
end
