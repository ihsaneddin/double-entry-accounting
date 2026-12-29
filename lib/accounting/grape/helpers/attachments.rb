# frozen_string_literal: true

module Accounting
  module Grape
    module Helpers
      module Attachments
        def self.included(base)
          base.helpers HelperMethods
        end

        module HelperMethods
          def attachment_class
            @attachment_class ||= attachment_class_finder || raise(::ActiveRecord::RecordNotFound)
          end

          def attachment_class_finder(identifier = class_context.attachment_name)
            ::Accounting::Models::Decorators::Attachment::Object.registered_classes.find do |klass|
              klass.attachment_name.to_s.pluralize == identifier.to_s.pluralize
            end
          end
        end
      end
    end
  end
end
