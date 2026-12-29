# frozen_string_literal: true

module Accounting
  module Grape
    module AttachmentTarget
      class Base < ::Accounting::Grape::Base
        include ::Accounting::Grape::Helpers::AttachmentTargets

        def self.draw(opts = {}, &block)
          api = duplicate(self)
          api.class_exec(&block) if block
          selection = api.default_query_scope
          by_attachment_target = proc do |selected, query|
            members = current_attachment_target.public_send(attachment_class.attachment_relation_name_on_target)
            (selected || query).where(id: members.select(:id))
          end
          path = opts.fetch(:namespace, "attachment_targets/:attachment_target_type/:attachment_target_id")
          mount_routes = proc do
            if (settings = opts.fetch(:attachments, true))
              options = settings.is_a?(Hash) ? settings : {}
              ::Accounting::Models::Decorators::Attachment::Object.registered_classes.each do |klass|
                mount Resources::Attachments.draw(klass.attachment_name, **options, resourceful: {default_query_scope: by_attachment_target}) {
                  default_query_scope(&selection) if selection
                }
              end
            end
          end
          path.present? ? api.namespace(path, &mount_routes) : api.instance_exec(&mount_routes)
          api
        end
      end
    end
  end
end
