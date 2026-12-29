# frozen_string_literal: true

module Accounting
  module Grape
    module Helpers
      module Books
        def self.included(base)
          base.helpers HelperMethods
        end

        module HelperMethods
          def book_class
            @book_class ||= book_class_finder || raise(::ActiveRecord::RecordNotFound)
          end

          def book_class_finder(identifier = class_context.book_name)
            ::Accounting::Models::Decorators::Book::Object.registered_classes.find do |klass|
              klass.book_name.to_s.pluralize == identifier.to_s.pluralize
            end
          end
        end
      end
    end
  end
end
