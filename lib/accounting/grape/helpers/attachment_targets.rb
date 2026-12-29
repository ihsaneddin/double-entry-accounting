# frozen_string_literal: true

module Accounting
  module Grape
    module Helpers
      module AttachmentTargets
        def self.included(base)
          base.helpers HelperMethods
        end

        module HelperMethods
          def current_attachment_target
            @current_attachment_target ||= begin
              record = attachment_target_class.accounting_attachment_target_config.api.finder(attachment_target_id)
              raise ActiveRecord::RecordNotFound unless record.is_a?(attachment_target_class) && record.persisted?

              record
            end
          end

          def attachment_target_class
            @attachment_target_class ||= begin
              matches = ::Accounting::Models::Decorators::AccountingAttachmentTarget.registered_classes.select do |klass|
                next if klass.abstract_class?

                config = klass.accounting_attachment_target_config
                config.api.enabled && [config.type, config.api.path].compact.any? do |identifier|
                  identifier.to_s.singularize == attachment_target_type.to_s.singularize
                end
              end
              matches.one? ? matches.first : raise(ActiveRecord::RecordNotFound)
            end
          end

          def attachment_target_type
            params[:attachment_target_type]
          end

          def attachment_target_id
            params[:attachment_target_id]
          end
        end
      end
    end
  end
end
