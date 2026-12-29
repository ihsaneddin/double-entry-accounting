# frozen_string_literal: true

module Accounting
  module Grape
    module Entity
      class Base < ::Accounting::Grape::Base
        include ::Accounting::Grape::Helpers::Entities

        def self.draw(opts = {}, &block)
          api = duplicate(self)
          api.class_exec(&block) if block
          selection = api.default_query_scope
          by_entity = proc do |selected, query|
            members = current_entity.public_send(book_class.book_relation_name_on_accounting_entity)
            (selected || query).where(id: members.select(:id))
          end
          path = opts.fetch(:namespace, "entities/:entity_type/:entity_id")
          mount_routes = proc do
            if (settings = opts.fetch(:books, true))
              options = settings.is_a?(Hash) ? settings : {}
              ::Accounting::Models::Decorators::Book::Object.registered_classes.each do |klass|
                mount Resources::Books.draw(klass.book_name, **options, resourceful: {default_query_scope: by_entity}) {
                  default_query_scope(&selection) if selection
                }
              end
            end
          end
          path.present? ? api.namespace(path, &mount_routes) : api.instance_exec(&mount_routes)
          api.mount Book::Base.draw(opts.merge(namespace: [path, "books/:book_id"].compact_blank.join("/"))) {
            default_query_scope(&selection) if selection
            helpers do
              def book_id
                @book_id ||= current_entity.accounting_books.find(params[:book_id]).id
              end
            end
          }
          api
        end
      end
    end
  end
end
