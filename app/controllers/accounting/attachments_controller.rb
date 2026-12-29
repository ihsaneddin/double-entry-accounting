# frozen_string_literal: true

module Accounting
  class AttachmentsController < ApplicationController
    include ::Accounting::Controllers::Concerns::CurrentAttachable

    default_query_scope do |query|
      query.merge(current_attachable.public_send(model_class_constant.attachment_relation_name_on_owner))
    end

    fetch_resource_and_collection! do
      model_klass "Accounting::Attachment"
      resource_var_name :attachment
    end
  end
end
