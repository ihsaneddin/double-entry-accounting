# frozen_string_literal: true

module Accounting
  module Grape
    module Helpers
      module Entities
        def self.included(base)
          base.helpers HelperMethods
        end

        module HelperMethods
          def current_entity
            @current_entity ||= begin
              record = entity_class.accounting_entity_config.api.finder(entity_id)
              raise ActiveRecord::RecordNotFound unless record.is_a?(entity_class) && record.persisted?

              record
            end
          end

          def entity_class
            @entity_class ||= begin
              matches = ::Accounting::Models::Decorators::AccountingEntity.registered_classes.select do |klass|
                next if klass.abstract_class?

                config = klass.accounting_entity_config
                config.api.enabled && [config.type, config.api.path].compact.any? do |identifier|
                  identifier.to_s.singularize == entity_type.to_s.singularize
                end
              end
              matches.one? ? matches.first : raise(ActiveRecord::RecordNotFound)
            end
          end

          def entity_type
            params[:entity_type]
          end

          def entity_id
            params[:entity_id]
          end
        end
      end
    end
  end
end
