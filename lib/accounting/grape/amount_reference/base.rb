# frozen_string_literal: true

module Accounting
  module Grape
    module AmountReference
      class Base < ::Accounting::Grape::Base
        include ::Accounting::Grape::Helpers::AmountReferences

        def self.draw(opts = {}, &block)
          api = duplicate(self)
          api.class_exec(&block) if block
          selection = api.default_query_scope
          by_amount_reference = proc do |selected, query|
            members = current_amount_reference.public_send(amount_class.amount_relation_name_on_accounting_amount_reference)
            (selected || query).where(id: members.select(:id))
          end
          path = opts.fetch(:namespace, "amount_references/:amount_reference_type/:amount_reference_id")
          mount_routes = proc do
            if (settings = opts.fetch(:amounts, true))
              options = settings.is_a?(Hash) ? settings : {}
              ::Accounting::Models::Decorators::Amount::Object.registered_classes.each do |klass|
                mount Resources::Amounts.draw(klass.amount_name, **options, resourceful: {default_query_scope: by_amount_reference}) {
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
