# frozen_string_literal: true

module Accounting
  module Grape
    module Attachable
      class Base < ::Accounting::Grape::Base
        include ::Accounting::Grape::Helpers::Attachables

        def self.draw(opts = {}, &block)
          api = duplicate(self)
          api.class_exec(&block) if block
          selection = api.default_query_scope
          by_attachable = proc do |selected, query|
            members = current_attachable.public_send(attachment_class.attachment_relation_name_on_owner)
            (selected || query).where(id: members.select(:id))
          end
          path = opts.fetch(:namespace, "attachables/:attachable_type/:attachable_id")
          mount_routes = proc do
            if (settings = opts.fetch(:attachments, true))
              options = settings.is_a?(Hash) ? settings : {}
              ::Accounting::Models::Decorators::Attachment::Object.registered_classes.each do |klass|
                mount Resources::Attachments.draw(klass.attachment_name, **options, resourceful: {default_query_scope: by_attachable}) {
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
