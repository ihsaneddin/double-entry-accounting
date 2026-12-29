# frozen_string_literal: true

module Accounting
  module Models::Decorators::Book::Object
    include ::Plugins.decorators.traits

    def self.included(base)
      raise ArgumentError, "expected Accounting::Book" unless base <= ::Accounting::Book
      base.include DependencyHooks
      base.extend ClassMethods
      base.include RelationHooks
      base.extend RelationHooks::ClassMethods
      base.inheritable_class_attribute :book_account_type
      base.book_account_type = ::Accounting.config.models.book.book_account_type
      base.inheritable_class_attribute :book_name
      base.book_name = base.name.demodulize.underscore
      base.eventable_bus_name = :accounting_book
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
        super | %w[name code currency parent_id]
      end

      def setup(&block)
        instance_exec(&block) if block_given?
      end

      def default(context = self)
        value = ::Accounting.config.models.book.default
        value.is_a?(Proc) ? context.instance_exec(&value) : value
      end

      def entry_callback(*args, &block)
        opts = args.extract_options!
        callback_name = args[0]
        method_name = args[1]
        opts = {source: :book, if: true, exclusive: false}.merge(opts)
        callback_for(::Accounting::Entry, callback_name, method_name, opts, &block)
      end

      def book_account_callback(*args, &block)
        opts = args.extract_options!
        callback_name = args[0]
        method_name = args[1]
        opts = {source: :book, if: true, exclusive: false}.merge(opts)
        callback_for(::Accounting::BookAccount, callback_name, method_name, opts, &block)
      end

      def statement_callback(*args, &block)
        opts = args.extract_options!
        callback_name = args[0]
        method_name = args[1]
        opts = {source: :book, if: true, exclusive: false}.merge(opts)
        callback_for(::Accounting::Statement, callback_name, method_name, opts, &block)
      end

      private

      def define_metadata_class(klass = ::Accounting.config.models.book.metadata_base_class_constant)
        custom_attributes_definition :metadata, klass, accessor: true, prefix: ""
      end
    end

    module RelationHooks
      extend ActiveSupport::Concern

      included do
        has_closure_tree dependent: :restrict_with_exception
        # Removing from this collection normally bypasses the child's parent
        # validation and closure_tree's path maintenance.
        children = reflect_on_association(:children)
        has_many :children, children.scope, **::Accounting::Models::Extensions::RestrictRemoval.options(**children.options)
        reporting = ::Accounting::Models::Extensions::RestrictRemoval.options(
          before_add: ->(*) { raise ActiveRecord::ReadOnlyRecord, "Set the parent on the Book" }
        )
        has_many :subtree_books, -> { unscope(:order) }, through: :descendant_hierarchies, source: :descendant, **reporting
        has_many :descendant_books, -> { unscope(:order) }, through: :children, source: :subtree_books
        belongs_to :owner, polymorphic: true, optional: true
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

        def book_relation_name_on_account
          self == base_class ? :books : :"book_#{book_name.to_s.pluralize}"
        end

        def book_relation_name_on_book_account
          self == base_class ? :book : :"book_#{book_name.to_s}"
        end

        def book_relation_name_on_entry
          self == base_class ? :book : :"book_#{book_name.to_s}"
        end

        def book_relation_name_on_statement
          self == base_class ? :book : :"book_#{book_name.to_s}"
        end

        def book_relation_name_on_accounting_entity
          self == base_class ? :accounting_books : :"accounting_book_#{book_name.to_s.pluralize}"
        end

        def book_relation_name
          self == base_class ? :book : :"book_#{book_name.to_s}"
        end

        private

        def define_relations
          define_book_account_relations
          define_account_relations
          define_entry_relations
          define_statement_relations
          define_accounting_entity_relations
        end

        def define_book_account_relations
          book_class = self
          ::Accounting::Models::Decorators::BookAccount::Object.registered_classes.each do |peer|
            define_book_account_relation(peer)
            peer.setup { define_book_relation(book_class) }
          end
        end

        def define_account_relations
          book_class = self
          ::Accounting::Models::Decorators::Account::Object.registered_classes.each do |peer|
            define_account_relation(peer)
            peer.setup { define_book_relation(book_class) }
          end
        end

        def define_account_relation(klass)
          relation = klass.account_relation_name_on_book
          through = ::Accounting::BookAccount.book_account_relation_name_on_book
          return unless reflect_on_association(through)
          return if reflect_on_association(relation)
          options = ::Accounting::Models::Extensions::RestrictRemoval.options(
            through: through, source: klass.account_relation_name_on_book_account
          )
          options[:extend] << ::Accounting::Models::Extensions::Accounts unless klass == klass.base_class
          has_many relation, **options
          %i[descendant subtree].each do |selection|
            has_many :"#{selection}_#{relation}", -> { distinct }, **options.merge(through: :"#{selection}_#{through}")
          end
        end

        def define_entry_relations
          book_class = self
          ::Accounting::Models::Decorators::Entry::Object.registered_classes.each do |peer|
            define_entry_relation(peer)
            peer.setup { define_book_relation(book_class) }
          end
        end

        def define_statement_relations
          book_class = self
          ::Accounting::Models::Decorators::Statement::Object.registered_classes.each do |peer|
            define_statement_relation(peer)
            peer.setup { define_book_relation(book_class) }
          end
        end

        def define_accounting_entity_relations
          book_class = self
          ::Accounting::Models::Decorators::AccountingEntity.registered_classes.each do |host|
            host.setup_accounting_entity_relation_hook { define_accounting_entity_book_relation(book_class) }
          end
        end

        def define_book_account_relation(klass)
          relation = klass.book_account_relation_name_on_book
          inverse = klass == klass.base_class ? :book : book_relation_name_on_book_account
          reflection = reflect_on_association(relation)
          return if reflection&.active_record == self && reflection.options[:inverse_of] == inverse

          extensions = klass.book_account_relation_extensions.dup
          selected = klass == klass.base_class ? book_account_type : klass.name
          if selected
            extensions << ::Plugins::Models::Extensions::Association::HasManyStiBuildersPatch.call(selected)
          end
          has_many relation, class_name: klass.name, foreign_key: :book_id, inverse_of: inverse,
                   extend: extensions, autosave: false, validate: false
          define_hierarchy_relations(relation, extend: klass.book_account_relation_extensions)
          if klass == klass.base_class
            ::Accounting::Models::Decorators::Account::Object.registered_classes.each { |account| define_account_relation(account) }
          end
        end

        def define_amount_relation(klass)
          relation = klass.amount_relation_name_on_book
          through = ::Accounting::Entry.entry_relation_name_on_book
          return unless reflect_on_association(through)
          return if reflect_on_association(relation)

          has_many relation, through: through, source: klass.amount_relation_name_on_entry, extend: klass.amount_relation_extensions
          extensions = [::Accounting::Models::Extensions::Amounts::OnBooks, *klass.amount_relation_extensions]
          define_hierarchy_relations(relation, extend: extensions)
        end

        def define_entry_relation(klass)
          relation = klass.entry_relation_name_on_book
          inverse = klass == klass.base_class ? :book : book_relation_name_on_entry
          return if reflect_on_association(relation)&.options&.dig(:inverse_of) == inverse
          options = {class_name: klass.name, foreign_key: :book_id, inverse_of: inverse, autosave: false, validate: false}
          if klass != klass.base_class
            options[:extend] = ::Plugins::Models::Extensions::Association::HasManyStiBuildersPatch.call(klass.name)
          end
          has_many relation, **options
          define_hierarchy_relations(relation)
          if klass == klass.base_class
            ::Accounting::Models::Decorators::Amount::Object.registered_classes.each { |amount| define_amount_relation(amount) }
          end
        end

        def define_statement_relation(klass)
          relation = klass.statement_relation_name_on_book
          inverse = klass == klass.base_class ? :book : book_relation_name_on_statement
          return if reflect_on_association(relation)&.options&.dig(:inverse_of) == inverse
          options = {class_name: klass.name, foreign_key: :book_id, inverse_of: inverse, autosave: false, validate: false}
          if klass != klass.base_class
            options[:extend] = ::Plugins::Models::Extensions::Association::HasManyStiBuildersPatch.call(klass.name)
          end
          has_many relation, **options
          define_hierarchy_relations(relation)
        end

        def define_hierarchy_relations(relation, **options)
          has_many :"descendant_#{relation}", -> { unscope(:order) }, through: :descendant_books, source: relation, **options
          has_many :"subtree_#{relation}", -> { unscope(:order) }, through: :subtree_books, source: relation, **options
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      def accounting_event_participants
        {accounting_entity: persisted_participant(:owner)}
      end

      module ClassMethods
        def inherited(child)
          super
          return unless child.name

          child.book_name = child.name.demodulize.underscore
          ::Accounting::Models::Decorators::Book::Object << child
        end
      end

      included do
        # A Book survives organizational changes, including detachment.
        # Reject destruction before closure_tree removes any of its paths.
        before_destroy prepend: true do
          errors.add(:base, :book_retained)
          throw :abort
        end
        validates :metadata, store_model: true
        delegate :trial_balance, to: :book_accounts
        after_initialize do
          next unless new_record? && owner&.accounting_entity?

          defaults = owner.accounting_entity_config.defaults.book
          self.name ||= defaults.name
          self.code ||= defaults.code
          self.currency ||= defaults.currency
        end
        before_validation { self.owner = owner if !owner_id && owner&.persisted? }
        before_validation on: :create do
          self.parent ||= owner.accounting_entity_parent_book if owner&.accounting_entity? && !parent_id
        end
        validates :name, :currency, presence: true
        validate do
          if owner || owner_id || owner_type
            errors.add(:owner, :invalid) unless owner&.accounting_entity?
          end
          if persisted? && will_save_change_to_currency?
            errors.add(:currency, :fixed) if self.class.lock.find(id).entries.exists?
          end
        end

        validate :validate_parent_change, on: :update, if: :will_save_change_to_parent_id?

        entry_callback :before_validation do |entry|
          entry.book = self if entry.new_record? && !entry.book_id && persisted?
        end
        statement_callback :before_validation do |statement|
          statement.book = self if statement.new_record? && !statement.book_id && persisted?
        end
        book_account_callback :before_validation do |position|
          position.book = self if position.new_record? && !position.book_id && persisted?
        end
        book_account_callback :validate do |position|
          selected = self.class.book_account_type
          if position.new_record? && selected && !position.is_a?(selected.constantize)
            position.errors.add(:type, :invalid)
          end
        end
        entry_callback :validate do |entry|
          entry.errors.add(:book, :unsaved_book) unless persisted?
          validate_entry_dates(entry)
        end
        entry_callback :before_save do |entry|
          check_entry_write!(entry)
        end
        entry_callback :before_destroy, source: :stored_book do |entry|
          check_entry_write!(entry)
        end
        api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            query.generic_search(search_params, filter_params, sort_params)
          end
          presenter "Accounting::Presenters::Book"
        end

        grape_api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            query.generic_search(search_params, filter_params, sort_params)
          end
          presenter "Accounting::Grape::Presenters::Book"
        end

        define_generic_ransack_search :code, :name, :currency
      end
    end

    module InstanceMethods
      def book_account_for(account_id)
        position = book_accounts.find_by(account_id: account_id)
        return position if position

        # A proposed position stays outside the Book's collection until the Entry writes it.
        candidate = yield if block_given?
        candidate || book_accounts.klass.new(book_id: id, account_id: account_id, type: self.class.book_account_type)
      end

      def closed_on?(date)
        governing_books.any? { |book| book.closings.any? { |closing| closing.covers?(date) } }
      end

      def validate_entry_dates(entry)
        dates = [entry.date_in_database, entry.date].compact.uniq
        entry.errors.add(:date, :closed) if dates.any? { |date| closed_on?(date) }
      end

      def check_entry_write!(entry)
        current = self.class.lock.find(id)
        # Serialize against closing and moving an ancestor, then read its current policy.
        current.ancestors.lock("FOR SHARE").pluck(:id)
        current.validate_entry_dates(entry)
        entry.errors.add(:book, :currency_changed) if current.currency != currency
        throw :abort if entry.errors.any?
      end

      private

      def governing_books
        persisted? ? [self, *ancestors] : [self, *parent&.self_and_ancestors]
      end

      def validate_parent_change
        current = self.class.lock.find(id)
        previous = current.ancestors.lock("FOR SHARE").to_a
        proposed = parent ? parent.self_and_ancestors.lock("FOR SHARE").to_a : []
        # A common ancestor keeps exactly the same entries in its subtree.
        affected = (previous - proposed) + (proposed - previous)
        affected.each do |book|
          next unless book.closings.any? { |closing| current.subtree_entries.exists?(date: closing.range) }

          errors.add(:parent, :closed_membership)
          break
        end
      end
    end
  end
end
