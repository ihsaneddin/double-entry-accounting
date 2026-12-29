# frozen_string_literal: true

module Accounting
  module Models::Decorators::AccountingAmountReference
    include ::Plugins.decorators.registered
    extend ::Plugins::Decorators::ConfigBuilder

    def self.default_options
      {
        metadata: {},
        type: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_") },
        api: plugins_config.build(
          enabled: true,
          path: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_").pluralize },
          finder: proc { |amount_reference_id| find(amount_reference_id) }
        ),
        builders: plugins_config.build(
          amount: proc { |entry, attributes = {}| entry.amounts.build(attributes.merge(reference: self)) }
        ),
        events: plugins_config.build(
          amount: plugins_config.build(created: nil, updated: nil, saved: nil, destroyed: nil)
        )
      }
    end

    def self.included(base)
      base.extend ClassMethods
      base.define_method(:accounting_amount_reference?) { self.class.accounting_amount_reference? }
    end

    module ClassMethods
      def accounting_amount_reference?
        false
      end

      def accounting_amount_reference(**options, &block)
        default_opts = ::Accounting::Models::Decorators::AccountingAmountReference.default_options
        ::Accounting::Models::Decorators::AccountingAmountReference.plugins_config.setup(
          self, "accounting_amount_reference_config", options, default_opts,
          method_prefix: "accounting_amount_reference", &block
        )
        include DependencyHooks
        include RelationHooks
        extend RelationHooks::ClassMethods
        include Hooks
        extend Hooks::ClassMethods
        include AmountCallbacks

        setup_accounting_amount_reference_relation_hook do
          define_referenced_amount_relations
        end
        Models::Decorators::AccountingAmountReference << self
        define_inheritable_singleton_method(:accounting_amount_reference?) { true }
        include InstanceMethods
      end
    end

    module DependencyHooks
      extend ActiveSupport::Concern

      included do
        include ::Plugins::Models::Concerns::ApiResource
        include ::Plugins.decorators.hooks
        include ::Plugins.decorators.method_annotations
        include ::Plugins.decorators.method_decorators
        include ::Plugins::Models::Concerns::RemoteCallbacks
        include ::Plugins.decorators.inheritables.singleton_methods
      end
    end

    module RelationHooks
      extend ActiveSupport::Concern

      included do
        before_destroy prepend: true do
          if ::Accounting::Amount.exists?(reference: self)
            errors.add(:base, :referenced_by_accounting_amounts)
            throw :abort
          end
        end

        existing = reflect_on_association(:accounting_amounts)
        options = ::Accounting::Amount.amount_relation_options(:reference_id, :reference)
        options.merge!(as: :reference, autosave: false, validate: false)
        options.merge!(existing.options) if existing
        has_many :accounting_amounts, existing&.scope, **::Accounting::Models::Extensions::RestrictRemoval.options(**options)
      end

      module ClassMethods
        def setup_accounting_amount_reference_relation_hook(&block)
          instance_exec(&block) if block_given?
        end

        private

        def define_referenced_amount_relations
          ::Accounting::Models::Decorators::Amount::Object.registered_classes.each do |klass|
            define_referenced_amount_relation(klass)
          end
        end

        def define_referenced_amount_relation(klass)
          klass.define_alternative_of_relation(self, relation: :reference) if name
          relation = klass.amount_relation_name_on_accounting_amount_reference
          existing = reflect_on_association(relation)
          return if existing&.extensions&.include?(::Accounting::Models::Extensions::RestrictRemoval)

          options = klass.amount_relation_options(:reference_id, :reference)
          options.merge!(as: :reference, autosave: false, validate: false)
          options.merge!(existing.options) if existing
          scope = existing&.scope || reflect_on_association(:accounting_amounts).scope
          filters = klass.amount_collection_filters
          selection = -> { (scope ? instance_exec(&scope) : all).where(filters) }
          has_many relation, selection, **::Accounting::Models::Extensions::RestrictRemoval.options(**options)
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      module ClassMethods
        def inherited(child)
          super
          return unless child.name
          ::Accounting::Models::Decorators::AccountingAmountReference << child
          after_class_defined(child) do
            child.setup_accounting_amount_reference_relation_hook do
              define_referenced_amount_relations
            end
          end
        end
      end
    end

    module AmountCallbacks
      extend ActiveSupport::Concern

      included do
        define_inheritable_singleton_method :accounting_amount_callback do |*args, &block|
          opts = args.extract_options!
          callback_name = args[0]
          method_name = args[1]
          opts = {source: :reference, if: true, exclusive: false}.merge(opts)
          callback_for(::Accounting::Amount, callback_name, method_name, opts, &block)
        end
      end
    end

    module InstanceMethods
      def build_accounting_amount(entry:, **attributes)
        accounting_amount_reference_config.builders.amount(entry, attributes)
      end
    end
  end
end
