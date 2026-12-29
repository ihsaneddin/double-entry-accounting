# frozen_string_literal: true

module Accounting
  module Models::Decorators::BookAccount::Object
    include ::Plugins.decorators.traits

    def self.included(base)
      raise ArgumentError, "expected Accounting::BookAccount" unless base <= ::Accounting::BookAccount
      base.include DependencyHooks
      base.extend ClassMethods
      base.include RelationHooks
      base.extend RelationHooks::ClassMethods
      base.inheritable_class_attribute :book_account_name
      base.book_account_name = base.name.demodulize.underscore
      base.eventable_bus_name = :accounting_book_account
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
        super | %w[book_id account_id]
      end

      def setup(&block)
        instance_exec(&block) if block_given?
      end

      def invalidate_balances(ids)
        where(id: ids).update_counters(balance_version: 1)
      end

      def ransackable_associations(_actor = nil)
        %w[account]
      end

      def amount_callback(*args, &block)
        opts = args.extract_options!
        callback_name = args[0]
        method_name = args[1]
        opts = {source: :book_account, if: true, exclusive: false}.merge(opts)
        callback_for(::Accounting::Amount, callback_name, method_name, opts, &block)
      end

      private

      def define_metadata_class(klass = ::Accounting.config.models.book_account.metadata_base_class_constant)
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

        def book_account_relation_extensions
          [::Accounting::Models::Extensions::Amounts::BookAccounts]
        end

        def book_account_relation_name_on_book
          self == base_class ? :book_accounts : :"book_account_#{book_account_name.to_s.pluralize}"
        end

        def book_account_relation_name_on_account
          self == base_class ? :book_accounts : :"book_account_#{book_account_name.to_s.pluralize}"
        end

        def book_account_relation_name_on_amount
          self == base_class ? :book_account : :"book_account_#{book_account_name.to_s}"
        end

        def book_account_relation_name
          self == base_class ? :book_account : :"book_account_#{book_account_name.to_s}"
        end

        def book_account_relation_name_on_accounting_entity
          self == base_class ? :accounting_book_accounts_through_books : :"accounting_book_account_#{book_account_name.to_s.pluralize}_through_books"
        end

        private

        def define_accounting_entity_relations
          book_account_class = self
          ::Accounting::Models::Decorators::AccountingEntity.registered_classes.each do |host|
            host.setup_accounting_entity_relation_hook { define_accounting_entity_book_account_relation(book_account_class) }
          end
        end

        def define_relations
          define_book_relations
          define_account_relations
          define_amount_relations
          define_accounting_entity_relations
        end

        def define_book_relations
          book_account_class = self
          ::Accounting::Models::Decorators::Book::Object.registered_classes.each do |peer|
            define_book_relation(peer)
            peer.setup { define_book_account_relation(book_account_class) }
          end
        end

        def define_account_relations
          book_account_class = self
          ::Accounting::Models::Decorators::Account::Object.registered_classes.each do |peer|
            define_account_relation(peer)
            peer.setup { define_book_account_relation(book_account_class) }
          end
        end

        def define_account_relation(klass)
          relation = klass.account_relation_name_on_book_account
          return if reflect_on_association(relation)
          belongs_to relation, class_name: klass.name, foreign_key: :account_id,
                     optional: klass != klass.base_class, inverse_of: book_account_relation_name_on_account
        end

        def define_amount_relations
          book_account_class = self
          ::Accounting::Models::Decorators::Amount::Object.registered_classes.each do |peer|
            define_amount_relation(peer)
            peer.setup { define_book_account_relation(book_account_class) }
          end
        end

        def define_book_relation(klass)
          relation = klass.book_relation_name_on_book_account
          return if reflect_on_association(relation)
          belongs_to relation, class_name: klass.name, foreign_key: :book_id,
                     optional: klass != klass.base_class, inverse_of: book_account_relation_name_on_book
        end

        def define_amount_relation(klass)
          relation = klass.amount_relation_name_on_book_account
          inverse = klass == klass.base_class ? :book_account : book_account_relation_name_on_amount
          return if reflect_on_association(relation)&.options&.dig(:inverse_of) == inverse
          # Only the Entry saves the movement.
          options = klass.amount_relation_options(:book_account_id, inverse)
          has_many relation, klass.amount_collection_scope, autosave: false, validate: false,
                   **::Accounting::Models::Extensions::RestrictRemoval.options(**options)
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      def accounting_event_participants
        persisted_participant(:book).accounting_event_participants
      end

      module ClassMethods
        def inherited(child)
          super
          return unless child.name

          child.book_account_name = child.name.demodulize.underscore
          ::Accounting::Models::Decorators::BookAccount::Object << child
        end
      end

      included do
        amount_callback :after_save do |line|
          self.class.base_class.invalidate_balances([id, line.book_account_id_before_last_save].compact)
        end
        amount_callback :after_destroy, source: proc { persisted_participant(:book_account) } do |_line|
          self.class.base_class.invalidate_balances(id)
        end

        api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            query.generic_search(search_params, filter_params, sort_params).distinct(false)
          end
          query_includes { [:book, :account] }
          presenter "Accounting::Presenters::BookAccount"
        end

        grape_api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            query.generic_search(search_params, filter_params, sort_params).distinct(false)
          end
          query_includes { [:book, :account] }
          presenter "Accounting::Grape::Presenters::BookAccount"
        end

        before_destroy prepend: true do
          errors.add(:base, :position_retained)
          throw :abort
        end
        validates :metadata, store_model: true
        validate on: :update do
          errors.add(:book, :fixed) if will_save_change_to_book_id?
          errors.add(:account, :fixed) if will_save_change_to_account_id?
        end
        delegate :period, to: :book
        validates :book, :account, presence: true
        validates :account_id, uniqueness: {scope: :book_id}
        define_generic_ransack_search :account_code, :account_name, :account_type
      end
    end

    module InstanceMethods
      def debits_balance(**range)
        debit_amounts.posted.total(**range)
      end

      def credits_balance(**range)
        credit_amounts.posted.total(**range)
      end

      def balance(from: period.from, to: period.to, cache: nil)
        calculate = lambda do
          totals = amounts.posted.group(:side).total(from: from, to: to)
          account.balance_for(totals["debit"], totals["credit"])
        end
        return calculate.call unless cache && !self.class.connection.transaction_open?

        ::Accounting.config.models.book_account.balance_caching(self, calculate, cache.merge(from: from, to: to))
      end

      def cached_balance(**options)
        range = options.extract!(:from, :to)
        balance(**range, cache: options)
      end

      def period_balance
        cached_balance(from: period.from, to: period.to)
      end

      def refresh_cached_balance_later(from: period.from, to: period.to)
        arguments = [id, "refresh_cached_balance", book_id, from&.iso8601, to&.iso8601]
        AfterCommitEverywhere.after_commit(connection: self.class.connection) do
          ::Accounting::BookAccountWorker.perform_async(*arguments)
        end
      end

      def balance_cache_key(from: period.from, to: period.to)
        # Two movements can commit in the same clock tick. Use the current
        # position revision even when this reader predates both writes.
        version = self.class.where(id: id).pick(:balance_version)
        raise ActiveRecord::RecordNotFound if version.nil?
        [self.class.connection.current_database, self.class.connection.schema_search_path,
         self.class.base_class.name, id, version, account.type, account.contra, ::Accounting::Entry.posted_states_by_type,
         "from-#{from}", "to-#{to}"]
      end

      def balance_before(date)
        date ? balance(from: nil, to: date.prev_day) : BigDecimal("0")
      end

      def amounts_with_balance(from: period.from, to: period.to)
        amounts.with_running_balance(normal_side: account.increases_on_credit? ? :credit : :debit, from: from, to: to)
      end

      def each_amount_with_balance(**range)
        return enum_for(__method__, **range) unless block_given?

        amounts_with_balance(**range).each { |line| yield line, line.running_balance }
      end
    end
  end
end
