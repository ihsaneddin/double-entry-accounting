# frozen_string_literal: true

module Accounting
  module Models::Decorators::Account::Object
    include ::Plugins.decorators.traits

    FAMILY_NAMES = %w[
      Accounting::Accounts::Asset Accounting::Accounts::Equity Accounting::Accounts::Expense
      Accounting::Accounts::Liability Accounting::Accounts::Revenue
    ].freeze

    def self.included(base)
      raise ArgumentError, "expected Accounting::Account" unless base <= ::Accounting::Account
      base.include DependencyHooks
      base.extend ClassMethods
      base.include RelationHooks
      base.extend RelationHooks::ClassMethods
      base.inheritable_class_attribute :account_name
      base.account_name = base.name.demodulize.underscore
      base.eventable_bus_name = :accounting_account
      base.include Hooks
      base.extend Hooks::ClassMethods
      self << base
      base.setup do
        define_metadata_class
        define_relations
        register_cycle_events
      end
      base.include InstanceMethods
      super(base) if defined?(super)
    end

    module DependencyHooks
      extend ActiveSupport::Concern

      included do
        include ::Plugins::Models::Concerns::CustomAttributes
        include ::Plugins::Models::Concerns::PolymorphicAlternative
        include ::Plugins::Models::Concerns::Eventable::PublishesEvents
        include ::Plugins::Models::Concerns::RemoteCallbacks
        include ::Plugins::Models::Concerns::ApiResource
        include ::Plugins::Models::Concerns::TracksTransactionRoot
        include ::Plugins.decorators.method_annotations
        include ::Plugins.decorators.method_decorators
        include ::Plugins.decorators.inheritables.singleton_methods
        include ::Plugins.decorators.hooks
        include ::Plugins::EngineCallbacks
        extend ::Plugins::Models::Concerns::Searchable::ClassMethods
        searchable
      end
    end

    module ClassMethods
      def ransackable_attributes(actor = nil)
        super | %w[name code type contra]
      end

      def setup(&block)
        instance_exec(&block) if block_given?
      end

      def types
        FAMILY_NAMES.map(&:constantize)
      end

      def family
        ::Accounting::Account.types.find { |type| self <= type }
      end

      def category
        family&.model_name&.element
      end

      def classified?
        root = family
        root.present? && normal_credit_balance == root.normal_credit_balance &&
          category == root.model_name.element
      end

      def balance(book: ::Accounting::Book.default, **range)
        raise ArgumentError, "A Book is required" unless book
        raise ArgumentError, "Select a classified account family" unless classified?

        book.public_send(account_relation_name_on_book).merge(all).balance(**range)
      end

      def book_account_callback(*args, &block)
        opts = args.extract_options!
        callback_name = args[0]
        method_name = args[1]
        opts = {source: :account, if: true, exclusive: false}.merge(opts)
        callback_for(::Accounting::BookAccount, callback_name, method_name, opts, &block)
      end

      private

      def define_metadata_class(klass = ::Accounting.config.models.account.metadata_base_class_constant)
        custom_attributes_definition :metadata, klass, accessor: true, prefix: ""
      end
    end

    module RelationHooks
      extend ActiveSupport::Concern

      module ClassMethods
        def inherited(child)
          super
          return unless child.name
          after_class_defined(child) do
            child.setup do
              define_relations
              register_cycle_events
            end
          end
        end

        def account_relation_name_on_book_account
          self == base_class ? :account : :"account_#{account_name.to_s}"
        end

        def account_relation_name_on_book
          self == base_class ? :accounts : :"account_#{account_name.to_s.pluralize}"
        end

        private

        def define_relations
          account_class = self
          ::Accounting::Models::Decorators::BookAccount::Object.registered_classes.each do |peer|
            define_book_account_relation(peer)
            peer.setup { define_account_relation(account_class) }
          end
          ::Accounting::Models::Decorators::Book::Object.registered_classes.each do |peer|
            define_book_relation(peer)
            peer.setup { define_account_relation(account_class) }
          end
        end

        def define_book_account_relation(klass)
          relation = klass.book_account_relation_name_on_account
          inverse = klass == klass.base_class ? :account : account_relation_name_on_book_account
          return if reflect_on_association(relation)&.options&.dig(:inverse_of) == inverse
          options = {class_name: klass.name, foreign_key: :account_id, inverse_of: inverse,
                     autosave: false, validate: false}
          if klass == klass.base_class
            options[:dependent] = :restrict_with_exception
          else
            options[:extend] = ::Plugins::Models::Extensions::Association::HasManyStiBuildersPatch.call(klass.name)
          end
          has_many relation, **options
          if klass == klass.base_class
            ::Accounting::Models::Decorators::Book::Object.registered_classes.each { |book| define_book_relation(book) }
          end
        end

        def define_book_relation(klass)
          relation = klass.book_relation_name_on_account
          through = ::Accounting::BookAccount.book_account_relation_name_on_account
          return unless reflect_on_association(through)
          return if reflect_on_association(relation)
          has_many relation, through: through, source: klass.book_relation_name_on_book_account,
                   **::Accounting::Models::Extensions::RestrictRemoval.options
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      module ClassMethods
        def inherited(child)
          if self == ::Accounting::Account && !FAMILY_NAMES.include?(child.name)
            raise TypeError, "Inherit from Asset, Liability, Equity, Revenue or Expense to specialize an Account"
          end

          super
          return unless child.name

          child.account_name = child.name.demodulize.underscore
          ::Accounting::Models::Decorators::Account::Object << child
        end
      end

      included do
        delegate :normal_credit_balance, :category, to: :class

        before_destroy do
          if definition_key_in_database.present?
            errors.add(:base, :default_account_retained)
            throw :abort
          end
        end
        validates :metadata, store_model: true
        validates :name, presence: true
        validates :contra, inclusion: {in: [true, false]}
        validate do
          errors.add(:type, :invalid) unless self.class.classified?
        end
        validate on: :update do
          errors.add(:definition_key, :fixed) if will_save_change_to_definition_key?
          errors.add(:contra, :fixed) if will_save_change_to_contra? && book_accounts.exists?
        end

        book_account_callback :before_validation do |position|
          position.account = self if position.new_record? && !position.account_id && persisted?
        end

        after_accounting_initialization do
          builder = ::Accounting.config.models.account.default_accounts_builder
          instance_exec(&builder) if builder.is_a?(Proc) && table_exists?
        end
        define_generic_ransack_search :code, :name, :type
      end
    end

    module InstanceMethods
      def balance_for(debits, credits)
        increases_on_credit? ? credits.to_d - debits.to_d : debits.to_d - credits.to_d
      end

      def contribution_to_category(balance)
        contra? ? -balance : balance
      end

      def increases_on_credit?
        normal_credit_balance ^ contra
      end
    end
  end
end
