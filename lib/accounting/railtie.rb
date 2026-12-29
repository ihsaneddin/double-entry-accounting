# frozen_string_literal: true

require "rails/railtie"

module Accounting
  class Railtie < ::Rails::Railtie
    initializer "accounting.initialize" do
      ActiveSupport.on_load(:active_record) do
        roles = [::Accounting::Models::Decorators::AccountingEntity,
                 ::Accounting::Models::Decorators::AccountingAttachable,
                 ::Accounting::Models::Decorators::AccountingAttachmentTarget,
                 ::Accounting::Models::Decorators::AccountingStatementConsumer,
                 ::Accounting::Models::Decorators::AccountingAmountReference,
                 ::Accounting::Models::Decorators::AccountingReference]
        roles.each { |role| include role }

        # Active Record keeps these decorators when Rails unloads the host classes.
        Rails.autoloaders.main.on_unload do |_name, klass, _path|
          roles.each { |role| role.registered_classes.delete(klass) } if klass.is_a?(Class)
        end
      end
    end
  end
end
