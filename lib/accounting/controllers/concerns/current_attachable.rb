# frozen_string_literal: true

module Accounting
  module Controllers
    module Concerns
      module CurrentAttachable
        extend ActiveSupport::Concern

        included do
          helper_method :current_attachable, :attachable_class, :attachable_type, :attachable_id
        end

        def current_attachable
          @current_attachable ||= begin
            record = attachable_class.accounting_attachable_config.api.finder(attachable_id)
            raise ActiveRecord::RecordNotFound unless record.is_a?(attachable_class) && record.persisted?

            record
          end
        end

        def attachable_class
          @attachable_class ||= begin
            matches = ::Accounting::Models::Decorators::AccountingAttachable.registered_classes.select do |klass|
              next if klass.abstract_class?

              config = klass.accounting_attachable_config
              config.api.enabled && [config.type, config.api.path].compact.any? do |identifier|
                identifier.to_s.singularize == attachable_type.to_s.singularize
              end
            end
            matches.one? ? matches.first : raise(ActiveRecord::RecordNotFound)
          end
        end

        def attachable_type
          params[:attachable_type]
        end

        def attachable_id
          params[:attachable_id]
        end
      end
    end
  end
end
