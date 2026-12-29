# frozen_string_literal: true

module Accounting
  module Grape
    module Consumer
      class Base < ::Accounting::Grape::Base
        include ::Accounting::Grape::Helpers::Consumers

        def self.draw(opts = {}, &block)
          api = duplicate(self)
          api.class_exec(&block) if block
          selection = api.default_query_scope
          by_consumer = proc do |selected, query|
            members = current_consumer.public_send(statement_class.statement_relation_name_on_accounting_statement_consumer)
            members = members.where(id: current_consumer.accounting_statements.select(:id)) unless statement_class.base_class?
            (selected || query).where(id: members.select(:id))
          end
          path = opts.fetch(:namespace, "consumers/:consumer_type/:consumer_id")
          mount_routes = proc do
            if (settings = opts.fetch(:statements, true))
              options = settings.is_a?(Hash) ? settings : {}
              ::Accounting::Models::Decorators::Statement::Object.registered_classes.each do |klass|
                mount Resources::Statements.draw(klass.statement_name, **options, resourceful: {default_query_scope: by_consumer}) {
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
