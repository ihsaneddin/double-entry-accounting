# frozen_string_literal: true

module Accounting
  module Grape
    module Helpers
      module BookAccounts
        def self.included(base)
          base.helpers HelperMethods
        end

        module HelperMethods
          def book_account_class
            @book_account_class ||= book_account_class_finder || raise(::ActiveRecord::RecordNotFound)
          end

          def book_account_class_finder(identifier = class_context.book_account_name)
            ::Accounting::Models::Decorators::BookAccount::Object.registered_classes.find do |klass|
              klass.book_account_name.to_s.pluralize == identifier.to_s.pluralize
            end
          end
        end
      end
    end
  end
end
