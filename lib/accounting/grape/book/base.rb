# frozen_string_literal: true

module Accounting
  module Grape
    module Book
      class Base < ::Accounting::Grape::Base
        def self.draw(opts = {}, &block)
          api = duplicate(self)
          api.helpers do
            def book_id
              params[:book_id]
            end
          end
          api.class_exec(&block) if block
          selection = api.default_query_scope
          by_book = proc do |selected, query|
            records = selected || query
            raise ActiveRecord::RecordNotFound if book_id.blank? && !selection

            book_id.present? ? records.where(book_id: book_id) : records
          end
          path = opts.fetch(:namespace, "books/:book_id")
          mount_routes = proc do
            if (settings = opts.fetch(:entries, true))
              options = settings.is_a?(Hash) ? settings : {}
              ::Accounting::Models::Decorators::Entry::Object.registered_classes.each do |klass|
                mount Resources::Entries.draw(klass.entry_name, **options, resourceful: {default_query_scope: by_book}) {
                  default_query_scope(&selection) if selection
                }
              end
            end

            if (settings = opts.fetch(:statements, true))
              options = settings.is_a?(Hash) ? settings : {}
              ::Accounting::Models::Decorators::Statement::Object.registered_classes.each do |klass|
                mount Resources::Statements.draw(klass.statement_name, **options, resourceful: {default_query_scope: by_book}) {
                  default_query_scope(&selection) if selection
                }
              end
            end

            if (settings = opts.fetch(:book_accounts, true))
              options = settings.is_a?(Hash) ? settings : {}
              ::Accounting::Models::Decorators::BookAccount::Object.registered_classes.each do |klass|
                mount Resources::BookAccounts.draw(klass.book_account_name, **options, resourceful: {default_query_scope: by_book}) {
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
