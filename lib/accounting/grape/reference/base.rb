# frozen_string_literal: true

module Accounting
  module Grape
    module Reference
      class Base < ::Accounting::Grape::Base
        include ::Accounting::Grape::Helpers::References

        def self.draw(opts = {}, &block)
          api = duplicate(self)
          api.class_exec(&block) if block
          selection = api.default_query_scope
          by_reference = proc do |selected, query|
            members = current_reference.public_send(entry_class.entry_relation_name_on_accounting_reference)
            (selected || query).where(id: members.select(:id))
          end
          path = opts.fetch(:namespace, "references/:reference_type/:reference_id")
          mount_routes = proc do
            if (settings = opts.fetch(:entries, true))
              options = settings.is_a?(Hash) ? settings : {}
              ::Accounting::Models::Decorators::Entry::Object.registered_classes.each do |klass|
                mount Resources::Entries.draw(klass.entry_name, **options, resourceful: {default_query_scope: by_reference}) {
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
