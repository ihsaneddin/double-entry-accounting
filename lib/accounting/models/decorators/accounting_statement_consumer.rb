# frozen_string_literal: true

module Accounting
  module Models::Decorators::AccountingStatementConsumer
    include ::Plugins.decorators.registered
    extend ::Plugins::Decorators::ConfigBuilder

    def self.default_options
      {
        metadata: {},
        type: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_") },
        api: plugins_config.build(
          enabled: true,
          path: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_").pluralize },
          finder: proc { |consumer_id| find(consumer_id) }
        ),
        builders: plugins_config.build(statement: proc { |attributes = {}| accounting_statements.build(attributes) }),
        defaults: plugins_config.build(statement: plugins_config.build(book: nil)),
        events: plugins_config.build(
          statement: plugins_config.build(created: nil, updated: nil, saved: nil, destroyed: nil)
        )
      }
    end

    def self.included(base)
      base.extend ClassMethods
      base.define_method(:accounting_statement_consumer?) { self.class.accounting_statement_consumer? }
    end

    module ClassMethods
      def accounting_statement_consumer?
        false
      end

      def accounting_statement_consumer(**options, &block)
        default_opts = ::Accounting::Models::Decorators::AccountingStatementConsumer.default_options
        ::Accounting::Models::Decorators::AccountingStatementConsumer.plugins_config.setup(
          self, "accounting_statement_consumer_config", options, default_opts,
          method_prefix: "accounting_statement_consumer", &block
        )
        include DependencyHooks
        include RelationHooks
        extend RelationHooks::ClassMethods
        include Hooks
        extend Hooks::ClassMethods
        include StatementCallbacks

        setup_accounting_statement_consumer_relation_hook do
          define_consumer_statement_relations
        end
        Models::Decorators::AccountingStatementConsumer << self
        define_inheritable_singleton_method(:accounting_statement_consumer?) { true }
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
          if ::Accounting::Statement.exists?(consumer: self)
            errors.add(:base, :consumes_accounting_statements)
            throw :abort
          end
        end

        existing = reflect_on_association(:accounting_statements)
        options = existing&.options || {as: :consumer, class_name: "Accounting::Statement", inverse_of: :consumer,
                                        autosave: false, validate: false}
        has_many :accounting_statements, existing&.scope, **::Accounting::Models::Extensions::RestrictRemoval.options(**options)
      end

      module ClassMethods
        def setup_accounting_statement_consumer_relation_hook(&block)
          instance_exec(&block) if block_given?
        end

        private

        def define_consumer_statement_relations
          ::Accounting::Models::Decorators::Statement::Object.registered_classes.each do |klass|
            define_consumer_statement_relation(klass)
          end
        end

        def define_consumer_statement_relation(klass)
          klass.define_alternative_of_relation(self, relation: :consumer) if name
          relation = klass.statement_relation_name_on_accounting_statement_consumer
          existing = reflect_on_association(relation)
          return if existing&.extensions&.include?(::Accounting::Models::Extensions::RestrictRemoval)

          options = existing&.options || {as: :consumer, class_name: klass.name, inverse_of: :consumer,
                                          autosave: false, validate: false}
          scope = existing&.scope || reflect_on_association(:accounting_statements).scope
          has_many relation, scope, **::Accounting::Models::Extensions::RestrictRemoval.options(**options)
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      module ClassMethods
        def inherited(child)
          super
          return unless child.name
          ::Accounting::Models::Decorators::AccountingStatementConsumer << child
          after_class_defined(child) do
            child.setup_accounting_statement_consumer_relation_hook do
              define_consumer_statement_relations
            end
          end
        end
      end
    end

    module StatementCallbacks
      extend ActiveSupport::Concern

      included do
        define_inheritable_singleton_method :accounting_statement_callback do |*args, &block|
          opts = args.extract_options!
          callback_name = args[0]
          method_name = args[1]
          opts = {source: :consumer, if: true, exclusive: false}.merge(opts)
          callback_for(::Accounting::Statement, callback_name, method_name, opts, &block)
        end
      end
    end

    module InstanceMethods
      def build_accounting_statement(**attributes)
        accounting_statement_consumer_config.builders.statement(attributes)
      end
    end
  end
end
