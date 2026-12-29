# frozen_string_literal: true

module Accounting
  module Models::Decorators::Amount::Object
    include ::Plugins.decorators.traits

    def self.included(base)
      raise ArgumentError, "expected Accounting::Amount" unless base <= ::Accounting::Amount
      base.include DependencyHooks
      base.extend ClassMethods
      base.include RelationHooks
      base.extend RelationHooks::ClassMethods
      base.inheritable_class_attribute :amount_name
      base.amount_name = base.name.demodulize.underscore
      base.eventable_bus_name = :accounting_amount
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
        super | %w[amount book_amount side currency book_account_id]
      end

      def ransackable_associations(_actor = nil)
        %w[book_account]
      end

      def setup(&block)
        instance_exec(&block) if block_given?
      end

      def entry_callback(*args, &block)
        opts = args.extract_options!
        callback_name = args[0]
        method_name = args[1]
        opts = {source: :amounts, if: true, exclusive: false}.merge(opts)
        callback_for(::Accounting::Entry, callback_name, method_name, opts, &block)
      end

      private

      def define_metadata_class(klass = ::Accounting.config.models.amount.metadata_base_class_constant)
        custom_attributes_definition :metadata, klass, accessor: true, prefix: ""
      end
    end

    module RelationHooks
      extend ActiveSupport::Concern

      included do
        belongs_to :reference, polymorphic: true, optional: true
      end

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

        def amount_relation_extensions
          [::Accounting::Models::Extensions::Amounts]
        end

        def amount_relation_options(foreign_key, inverse)
          extensions = amount_relation_extensions.dup
          unless self == base_class
            extensions << ::Plugins::Models::Extensions::Association::HasManyStiBuildersPatch.call(name)
          end
          {class_name: amount_collection_class.name, foreign_key: foreign_key, inverse_of: inverse, extend: extensions}
        end

        def amount_collection_class
          self
        end

        def amount_collection_filters
          {}
        end

        def amount_collection_scope
          filters = amount_collection_filters
          -> { where(filters) } if filters.any?
        end

        def includes_amount?(line)
          line.is_a?(amount_collection_class) && amount_collection_filters.all? { |key, value| line[key] == value }
        end

        def amount_relation_name_on_book_account
          self == base_class ? :amounts : :"amount_#{amount_name.to_s.pluralize}"
        end

        def amount_relation_name_on_book
          self == base_class ? :amounts : :"amount_#{amount_name.to_s.pluralize}"
        end

        def amount_relation_name_on_entry
          self == base_class ? :amounts : :"amount_#{amount_name.to_s.pluralize}"
        end

        def amount_relation_name_on_accounting_reference
          self == base_class ? :accounting_amounts_through_entries : :"accounting_amount_#{amount_name.to_s.pluralize}_through_entries"
        end

        def amount_relation_name_on_accounting_amount_reference
          self == base_class ? :accounting_amounts : :"accounting_amount_#{amount_name.to_s.pluralize}"
        end

        def amount_relation_name_on_accounting_entity
          self == base_class ? :accounting_amounts_through_books : :"accounting_amount_#{amount_name.to_s.pluralize}_through_books"
        end

        private

        def define_accounting_entity_relations
          amount_class = self
          ::Accounting::Models::Decorators::AccountingEntity.registered_classes.each do |host|
            host.setup_accounting_entity_relation_hook { define_accounting_entity_amount_relation(amount_class) }
          end
        end

        def define_accounting_reference_relations
          amount_class = self
          ::Accounting::Models::Decorators::AccountingReference.registered_classes.each do |host|
            host.setup_accounting_reference_relation_hook { define_accounting_reference_amount_relation(amount_class) }
          end
        end

        def define_amount_reference_relations
          amount_class = self
          ::Accounting::Models::Decorators::AccountingAmountReference.registered_classes.each do |host|
            host.setup_accounting_amount_reference_relation_hook { define_referenced_amount_relation(amount_class) }
          end
        end

        def define_relations
          define_book_account_relations
          define_entry_relations
          amount_class = self
          ::Accounting::Models::Decorators::Book::Object.registered_classes.each do |book|
            book.setup { define_amount_relation(amount_class) }
          end
          define_accounting_entity_relations
          define_accounting_reference_relations
          define_amount_reference_relations
        end

        def define_book_account_relations
          amount_class = self
          ::Accounting::Models::Decorators::BookAccount::Object.registered_classes.each do |peer|
            define_book_account_relation(peer)
            peer.setup { define_amount_relation(amount_class) }
          end
        end

        def define_entry_relations
          amount_class = self
          ::Accounting::Models::Decorators::Entry::Object.registered_classes.each do |peer|
            define_entry_relation(peer)
            peer.setup { define_amount_relation(amount_class) }
          end
        end

        def define_book_account_relation(klass)
          relation = klass.book_account_relation_name_on_amount
          return if reflect_on_association(relation)
          belongs_to relation, class_name: klass.name, foreign_key: :book_account_id,
                     optional: true, autosave: false, inverse_of: amount_relation_name_on_book_account
          define_method(:"#{relation}=") do |position|
            if position && account_id && position.account_id != account_id
              raise ArgumentError, "Change the account through account= or account_id="
            end

            super(position)
          end
        end

        def define_entry_relation(klass)
          relation = klass.entry_relation_name_on_amount
          return if reflect_on_association(relation)
          belongs_to relation, class_name: klass.name, foreign_key: :entry_id,
                     optional: klass != klass.base_class, inverse_of: amount_relation_name_on_entry
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      def accounting_event_participants
        stored_entry.accounting_event_participants.merge(accounting_amount_reference: stored_reference)
      end

      module ClassMethods
        def inherited(child)
          super
          return unless child.name

          child.amount_name = child.name.demodulize.underscore
          ::Accounting::Models::Decorators::Amount::Object << child
        end
      end

      included do
        validates :metadata, store_model: true
        before_validation do
          self.reference = reference if !reference_id && reference&.persisted?
          next unless will_save_change_to_reference_id? || will_save_change_to_reference_type?
          next if reference && !reference.accounting_amount_reference?

          self.reference_metadata = reference&.accounting_amount_reference_metadata.deep_dup
        end
        validate do
          next unless reference || reference_type || reference_id

          errors.add(:reference, :invalid) unless reference&.accounting_amount_reference? && reference.persisted?
        end
        delegate :book_currency, to: :entry, allow_nil: true
        entry_callback :before_validation do |movement|
          self.currency ||= movement.currency || movement.book_currency
        end
        before_validation do
          next unless book_account&.new_record? && entry&.book
          next if book_account.book_id && book_account.book_id != entry.book_id

          self.book_account = entry.book.book_account_for(account_id) { book_account if book_account.book_id }
        end
        validates :currency, presence: true
        delegate :posted?, to: :entry, prefix: true, allow_nil: true
        with_options if: :entry_posted? do
          validates :account, :side, :book_amount, presence: true
          validates :amount, :book_amount, numericality: {greater_than: 0}
          validates :book_amount, comparison: {equal_to: :amount}, if: -> { currency == book_currency && amount.present? }
        end
        validate :validate_book_account

        before_save { self[:book_amount] = book_amount }
        before_save :persist_book_account
        validates :entry, presence: true
        validates :composition_key, presence: true, uniqueness: {scope: :entry_id}, allow_nil: true
        validate on: :update do
          errors.add(:composition_key, :fixed) if will_save_change_to_composition_key?
        end
        validates :side, inclusion: {in: %w[debit credit]}, allow_nil: true
        scope :during, ->(from:, to:) do
          raise ArgumentError, "Invalid date range" if from && to && from > to

          from || to ? joins(:entry).where(accounting_entries: {date: from..to}) : all
        end
        scope :posted, -> { joins(:entry).merge(::Accounting::Entry.posted) }
        api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            query.generic_search(search_params, filter_params, sort_params)
          end
          query_includes { [:entry, {book_account: :account}] }
          presenter "Accounting::Presenters::Amount"
        end

        grape_api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            query.generic_search(search_params, filter_params, sort_params)
          end
          query_includes { [:entry, {book_account: :account}] }
          presenter "Accounting::Grape::Presenters::Amount"
        end

        define_generic_ransack_search :side, :currency, :book_account_account_name, :book_account_account_code
      end
    end

    module InstanceMethods
      def debit?
        side == "debit"
      end

      def credit?
        side == "credit"
      end

      def in_book_currency?
        (currency || entry&.currency || book_currency) == book_currency
      end

      def reverse_into(reversal)
        reversal.public_send(debit? ? :credit : :debit, account, amount,
                             currency: currency, book_amount: book_amount, reference: reference)
      end

      # A native valuation is derived until persistence. Validation must never
      # turn it into a host-supplied valuation for a later foreign amount.
      def book_amount
        return super if will_save_change_to_book_amount?
        return super unless will_save_change_to_amount? || will_save_change_to_currency?

        amount if in_book_currency?
      end

      # A new foreign amount can legitimately have the same rounded valuation.
      def book_amount=(value)
        book_amount_will_change! if persisted?
        super
      end

      delegate :account, :account_id, to: :book_account, allow_nil: true

      def account=(value)
        raise ActiveRecord::AssociationTypeMismatch unless value.nil? || value.is_a?(::Accounting::Account)

        self.account_id = value&.id
      end

      def book_account_id=(value)
        self.book_account = value.present? ? ::Accounting::BookAccount.find(value) : nil
      end

      def stored_reference
        persisted_participant(:reference)
      end

      def stored_entry
        persisted_participant(:entry)
      end

      def account_id=(value)
        return if value.present? && account_id.to_s == value.to_s && book_account.book_id == entry&.book_id

        return self.book_account = nil if value.blank?

        build_book_account(account_id: value)
      end

      private

      def validate_book_account
        errors.add(:entry, :fixed) if persisted? && will_save_change_to_entry_id?
        return unless book_account

        errors.add(:account, :invalid) unless account.is_a?(::Accounting::Account) && account.persisted?

        if book_account.book_id != entry&.book_id
          errors.add(:book_account, :wrong_book)
        elsif book_account.persisted?
          errors.add(:book_account, :fixed) if book_account.will_save_change_to_book_id? || book_account.will_save_change_to_account_id?
        elsif !book_account.valid?
          # Another Entry may have established this pair since the first lookup.
          if book_account.errors.of_kind?(:account_id, :taken)
            self.book_account = entry.book.book_account_for(account_id) { book_account }
          end
          errors.add(:book_account, :invalid) if book_account.new_record?
        end
      end

      def persist_book_account
        return unless book_account&.new_record?

        # Another movement or a preceding line may have established this pair.
        self.book_account = entry.book.book_account_for(account_id) do
          book_account.book = entry.book
          book_account.save!
          book_account
        end
      end
    end
  end
end
