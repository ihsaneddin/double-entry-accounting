# frozen_string_literal: true

module Accounting
  module Models::Decorators::AccountingEntity
    include ::Plugins.decorators.registered
    extend ::Plugins::Decorators::ConfigBuilder

    def self.default_options
      {
        parent_book: nil,
        type: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_") },
        api: plugins_config.build(
          enabled: true,
          path: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_").pluralize },
          finder: proc { |entity_id| find(entity_id) }
        ),
        builders: plugins_config.build(book: proc { |attributes = {}| accounting_books.build(attributes) }),
        defaults: plugins_config.build(
          book: plugins_config.build(name: nil, code: nil, currency: nil)
        ),
        events: plugins_config.build(
          book: plugins_config.build(created: nil, updated: nil, saved: nil, destroyed: nil),
          entry: plugins_config.build(created: nil, updated: nil, saved: nil, destroyed: nil),
          amount: plugins_config.build(created: nil, updated: nil, saved: nil, destroyed: nil),
          book_account: plugins_config.build(created: nil, updated: nil, saved: nil, destroyed: nil),
          statement: plugins_config.build(created: nil, updated: nil, saved: nil, destroyed: nil)
        )
      }
    end

    def self.included(base)
      base.extend ClassMethods
      base.define_method(:accounting_entity?) { self.class.accounting_entity? }
    end

    module ClassMethods
      def accounting_entity?
        false
      end

      def accounting_entity(**options, &block)
        default_opts = ::Accounting::Models::Decorators::AccountingEntity.default_options
        ::Accounting::Models::Decorators::AccountingEntity.plugins_config.setup(
          self, "accounting_entity_config", options, default_opts,
          method_prefix: "accounting_entity", &block
        )
        include DependencyHooks
        include RelationHooks
        extend RelationHooks::ClassMethods
        include Hooks
        extend Hooks::ClassMethods
        include BookCallbacks

        setup_accounting_entity_relation_hook do
          define_accounting_entity_book_relations
          define_accounting_entity_entry_relations
          define_accounting_entity_book_account_relations
          define_accounting_entity_statement_relations
          define_accounting_entity_amount_relations
        end
        Models::Decorators::AccountingEntity << self
        define_inheritable_singleton_method(:accounting_entity?) { true }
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
          if ::Accounting::Book.exists?(owner: self)
            errors.add(:base, :owns_accounting_books)
            throw :abort
          end
        end

        existing = reflect_on_association(:accounting_books)
        options = existing&.options || {as: :owner, class_name: "Accounting::Book", inverse_of: :owner,
                                        autosave: false, validate: false}
        has_many :accounting_books, existing&.scope, **::Accounting::Models::Extensions::RestrictRemoval.options(**options)
      end

      module ClassMethods
        def setup_accounting_entity_relation_hook(&block)
          instance_exec(&block) if block_given?
        end

        private

        def define_accounting_entity_book_relations
          ::Accounting::Models::Decorators::Book::Object.registered_classes.each do |klass|
            define_accounting_entity_book_relation(klass)
          end
        end

        def define_accounting_entity_book_relation(klass)
          klass.define_alternative_of_relation(self, relation: :owner) if name
          relation = klass.book_relation_name_on_accounting_entity
          existing = reflect_on_association(relation)
          return if existing&.extensions&.include?(::Accounting::Models::Extensions::RestrictRemoval)

          options = existing&.options || {as: :owner, class_name: klass.name, inverse_of: :owner,
                                          autosave: false, validate: false}
          has_many relation, existing&.scope, **::Accounting::Models::Extensions::RestrictRemoval.options(**options)
        end

        def define_accounting_entity_entry_relations
          ::Accounting::Models::Decorators::Entry::Object.registered_classes.each do |klass|
            define_accounting_entity_entry_relation(klass)
          end
        end

        def define_accounting_entity_entry_relation(klass)
          relation = klass.entry_relation_name_on_accounting_entity
          return if reflect_on_association(relation)

          has_many relation,
                   through: ::Accounting::Book.book_relation_name_on_accounting_entity,
                   source: klass.entry_relation_name_on_book
        end

        def define_accounting_entity_book_account_relations
          ::Accounting::Models::Decorators::BookAccount::Object.registered_classes.each do |klass|
            define_accounting_entity_book_account_relation(klass)
          end
        end

        def define_accounting_entity_book_account_relation(klass)
          relation = klass.book_account_relation_name_on_accounting_entity
          return if reflect_on_association(relation)

          has_many relation,
                   through: ::Accounting::Book.book_relation_name_on_accounting_entity,
                   source: klass.book_account_relation_name_on_book
        end

        def define_accounting_entity_statement_relations
          ::Accounting::Models::Decorators::Statement::Object.registered_classes.each do |klass|
            define_accounting_entity_statement_relation(klass)
          end
        end

        def define_accounting_entity_statement_relation(klass)
          relation = klass.statement_relation_name_on_accounting_entity
          return if reflect_on_association(relation)

          has_many relation,
                   through: ::Accounting::Book.book_relation_name_on_accounting_entity,
                   source: klass.statement_relation_name_on_book
        end

        def define_accounting_entity_amount_relations
          ::Accounting::Models::Decorators::Amount::Object.registered_classes.each do |klass|
            define_accounting_entity_amount_relation(klass)
          end
        end

        def define_accounting_entity_amount_relation(klass)
          relation = klass.amount_relation_name_on_accounting_entity
          return if reflect_on_association(relation)

          has_many relation,
                   through: ::Accounting::Book.book_relation_name_on_accounting_entity,
                   source: klass.amount_relation_name_on_book
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      module ClassMethods
        def inherited(child)
          super
          return unless child.name
          ::Accounting::Models::Decorators::AccountingEntity << child
          after_class_defined(child) do
            child.setup_accounting_entity_relation_hook do
              define_accounting_entity_book_relations
              define_accounting_entity_entry_relations
              define_accounting_entity_book_account_relations
              define_accounting_entity_statement_relations
              define_accounting_entity_amount_relations
            end
          end
        end
      end
    end

    module BookCallbacks
      extend ActiveSupport::Concern

      included do
        define_inheritable_singleton_method :accounting_book_callback do |*args, &block|
          opts = args.extract_options!
          callback_name = args[0]
          method_name = args[1]
          opts = {source: :owner, if: true, exclusive: false}.merge(opts)
          callback_for(::Accounting::Book, callback_name, method_name, opts, &block)
        end
      end
    end

    module InstanceMethods
      def build_accounting_book(**attributes)
        accounting_entity_config.builders.book(attributes)
      end
    end
  end
end
