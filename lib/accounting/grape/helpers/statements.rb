# frozen_string_literal: true

module Accounting
  module Grape
    module Helpers
      module Statements
        def self.included(base)
          base.helpers HelperMethods
        end

        module HelperMethods
          def statement_class
            @statement_class ||= statement_class_finder || raise(::ActiveRecord::RecordNotFound)
          end

          def statement_class_finder(identifier = class_context.statement_name)
            ::Accounting::Models::Decorators::Statement::Object.registered_classes.find do |klass|
              klass.statement_name.to_s.pluralize == identifier.to_s.pluralize
            end
          end
        end
      end
    end
  end
end
