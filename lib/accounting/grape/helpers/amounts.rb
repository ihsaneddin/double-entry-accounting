# frozen_string_literal: true

module Accounting
  module Grape
    module Helpers
      module Amounts
        def self.included(base)
          base.helpers HelperMethods
        end

        module HelperMethods
          def amount_class
            @amount_class ||= amount_class_finder || raise(::ActiveRecord::RecordNotFound)
          end

          def amount_class_finder(identifier = class_context.amount_name)
            ::Accounting::Models::Decorators::Amount::Object.registered_classes.find do |klass|
              klass.amount_name.to_s.pluralize == identifier.to_s.pluralize
            end
          end
        end
      end
    end
  end
end
