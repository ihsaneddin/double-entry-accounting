# frozen_string_literal: true

module Accounting
  module AttachmentTarget
    class AttachmentsController < ::Accounting::AttachmentsController
      include ::Accounting::Controllers::Concerns::CurrentAttachmentTarget

      default_query_scope do |query|
        members = current_attachment_target.public_send(model_class_constant.attachment_relation_name_on_target)
        query.where(id: members.select(:id))
      end
    end
  end
end
