# frozen_string_literal: true

module Accounting
  module Models::Decorators::Entry::Object
    include ::Plugins.decorators.traits

    def self.included(base)
      raise ArgumentError, "expected Accounting::Entry" unless base <= ::Accounting::Entry
      base.include DependencyHooks
      base.include StateHooks
      base.extend ClassMethods
      base.include RelationHooks
      base.extend RelationHooks::ClassMethods
      base.inheritable_class_attribute :entry_name, :posted_states
      base.posted_states = ::Accounting.config.models.entry.posted_states.dup.freeze
      base.private_class_method :posted_states=
      base.entry_name = base.name.demodulize.underscore
      base.eventable_bus_name = :accounting_entry
      base.include Hooks
      base.extend Hooks::ClassMethods
      self << base
      base.setup do
        define_metadata_class
        define_relations
        register_cycle_events
        register_state_events
        register_state_method_helpers
        define_state_alias_scopes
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

    module StateHooks
      extend ActiveSupport::Concern

      included do
        state_machine :state, initial: :posted do
          event :post do
            transition pending: :posted
          end

          around_transition any => any do |entry, transition, run|
            entry.with_state_transition(transition) do
              previous = entry.metadata.deep_dup
              begin
                throw :halt unless entry.state_machine_run_event_guards_for_transition(transition)
                run.call
                completed = true
              ensure
                entry.metadata = previous unless completed
              end
            end
          end
        end
      end

      class_methods do
        def posted_state_values
          posted_states.map { |name| state_machine(:state).states.fetch(name).value }
        end

        def posted_states_by_type
          types = ([self] + descendants).index_by(&:sti_name)
          types[nil] = self if base_class?
          types.transform_values(&:posted_state_values)
        end

        def posted
          posted_states_by_type.map do |type, states|
            where(inheritance_column => type, state: states)
          end.reduce(:or)
        end

        def before_state_transition(*args, &block)
          opts = args.extract_options!
          from = opts[:from]
          to = opts[:to]

          machine_names = args.blank? ? state_machines.keys : args
          machine_names.each do |machine_name|
            machine_key = machine_name || :state
            next unless state_machines.keys.include?(machine_key)

            state_machine(machine_key) do
              before_transition (from || any) => (to || any) do |record, transition|
                args = transition.args.dup
                kwargs = args.last.is_a?(Hash) ? args.pop : {}
                record.with_state_transition(transition) { record.instance_exec(*args, **kwargs, &block) }
              end
            end
          end
        end

        def after_state_transition(*args, &block)
          opts = args.extract_options!
          from = opts[:from]
          to = opts[:to]

          machine_names = args.blank? ? state_machines.keys : args
          machine_names.each do |machine_name|
            machine_key = machine_name || :state
            next unless state_machines.keys.include?(machine_key)

            state_machine(machine_key) do
              after_transition (from || any) => (to || any) do |record, transition|
                args = transition.args.dup
                kwargs = args.last.is_a?(Hash) ? args.pop : {}
                record.with_state_transition(transition) { record.instance_exec(*args, **kwargs, &block) }
              end
            end
          end
        end
      end

      def with_state_transition(transition)
        previous = @_state_machine_transition
        @_state_machine_transition = transition
        yield
      ensure
        @_state_machine_transition = previous
      end

      def current_state_transition
        @_state_machine_transition
      end
    end

    module ClassMethods
      def ransackable_attributes(actor = nil)
        super | %w[date state description currency]
      end

      def ransackable_associations(_actor = nil)
        %w[amounts]
      end

      def setup(&block)
        instance_exec(&block) if block_given?
      end

      def amount_callback(*args, &block)
        opts = args.extract_options!
        callback_name = args[0]
        method_name = args[1]
        opts = {source: :entry, if: true, exclusive: false}.merge(opts)
        callback_for(::Accounting::Amount, callback_name, method_name, opts, &block)
      end

      private

      def register_state_events
        state_machine(:state).states.each do |state|
          register_callback_event(:"state.#{state.name}")
        end
        return unless base_class?

        after_save do
          if saved_change_to_state?
            publish_callback_event(:"state.#{state_name}", state: state.dup, previous_state: state_before_last_save)
          end
        end
      end

      def register_state_method_helpers
        state_machine(:state).states.each do |st|
          st_name = st.name
          next if method_defined?("after_state_#{st_name}?")

          define_method "after_state_#{st_name}?" do
            saved_change_to_state? && state?(st_name)
          end
          define_method "state_will_be_#{st_name}?" do
            will_save_change_to_state? && state?(st_name)
          end
        end
      end

      def define_state_alias_scopes
        state_machine(:state).states.each do |state_def|
          state_name = state_def.name
          scope state_name, -> { with_state(state_name) } unless respond_to?(state_name)
        end
      end

      def define_metadata_class(klass = ::Accounting.config.models.entry.metadata_base_class_constant)
        custom_attributes_definition :metadata, klass, accessor: true, prefix: ""
      end
    end

    module RelationHooks
      extend ActiveSupport::Concern

      included do
        belongs_to :reference, polymorphic: true, optional: true
      end

      private

      def include_new_amount(line)
        association(:amounts).add_to_target(line, replace: true) if line.new_record?
      end

      def remove_new_amount(line)
        amounts.delete(line) if line.new_record?
      end

      module ClassMethods
        def inherited(child)
          super
          return unless child.name
          after_class_defined(child) do
            child.posted_states.freeze
            child.setup do
              define_relations
              register_cycle_events
              register_state_events
              register_state_method_helpers
              define_state_alias_scopes
            end
          end
        end

        def entry_relation_name_on_book
          self == base_class ? :entries : :"entry_#{entry_name.to_s.pluralize}"
        end

        def entry_relation_name_on_amount
          self == base_class ? :entry : :"entry_#{entry_name.to_s}"
        end

        def entry_relation_name_on_accounting_reference
          self == base_class ? :accounting_entries : :"accounting_entry_#{entry_name.to_s.pluralize}"
        end

        def entry_relation_name_on_accounting_entity
          self == base_class ? :accounting_entries_through_books : :"accounting_entry_#{entry_name.to_s.pluralize}_through_books"
        end

        private

        def define_accounting_entity_relations
          entry_class = self
          ::Accounting::Models::Decorators::AccountingEntity.registered_classes.each do |host|
            host.setup_accounting_entity_relation_hook { define_accounting_entity_entry_relation(entry_class) }
          end
        end

        def define_relations
          define_book_relations
          define_amount_relations
          define_accounting_reference_relations
          define_accounting_entity_relations
        end

        def define_book_relations
          entry_class = self
          ::Accounting::Models::Decorators::Book::Object.registered_classes.each do |peer|
            define_book_relation(peer)
            peer.setup { define_entry_relation(entry_class) }
          end
        end

        def define_amount_relations
          entry_class = self
          ::Accounting::Models::Decorators::Amount::Object.registered_classes.each do |peer|
            define_amount_relation(peer)
            peer.setup { define_entry_relation(entry_class) }
          end
        end

        def define_accounting_reference_relations
          entry_class = self
          ::Accounting::Models::Decorators::AccountingReference.registered_classes.each do |host|
            host.setup_accounting_reference_relation_hook { define_accounting_reference_entry_relation(entry_class) }
          end
        end

        def define_book_relation(klass)
          relation = klass.book_relation_name_on_entry
          return if reflect_on_association(relation)
          belongs_to relation, class_name: klass.name, foreign_key: :book_id,
                     optional: klass != klass.base_class, inverse_of: entry_relation_name_on_book
        end

        def define_amount_relation(klass)
          relation = klass.amount_relation_name_on_entry
          return if reflect_on_association(relation)

          options = klass.amount_relation_options(:entry_id, :entry)
          options[:extend].unshift(::Accounting::Models::Extensions::Amounts::OnEntry)
          options[:validate] = false
          if klass.base_class?
            # A join on the editable collection can load only the qualifying
            # lines. Entry delivery reads the entire recorded movement separately.
            has_many :recorded_amounts, -> { readonly }, **::Accounting::Models::Extensions::RestrictRemoval.options(
              class_name: klass.name, foreign_key: :entry_id, inverse_of: :entry, autosave: false
            )
            options[:dependent] = :destroy
          else
            options.merge!(after_add: :include_new_amount, after_remove: :remove_new_amount,
                           before_remove: ::Accounting::Models::Extensions::RestrictRemoval)
          end
          has_many relation, klass.amount_collection_scope, **options do
            define_method(:amount_class) { klass }
          end
          accepts_nested_attributes_for relation, allow_destroy: true, reject_if: :all_blank

          # An Entry edits one complete movement. Every typed reader and nested
          # writer must use those same instances, including first and find.
          define_method(relation) { super().tap(&:load_target) }
          unless klass.base_class?
            reflect_on_association(relation).autosave = false
            define_method(:"#{relation}_attributes=") do |attributes|
              public_send(relation)
              super(attributes)
            end
          end
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      def accounting_event_participants
        stored_book.accounting_event_participants.merge(accounting_reference: stored_reference)
      end

      module ClassMethods
        def inherited(child)
          super
          return unless child.name

          child.entry_name = child.name.demodulize.underscore
          ::Accounting::Models::Decorators::Entry::Object << child
        end
      end

      included do
        define_inheritable_singleton_method :event_guard do |*args, &fallback|
          raise ArgumentError, "event_guard requires at least one argument" if args.empty?

          method_name, event_name =
            if args.size == 2
              args
            else
              [nil, args.first]
            end

          method_name ||= "guard_of_event_#{SecureRandom.hex(12)}"
          define_method(method_name, &fallback) if fallback
          annotate_method(method_name, event_guard_of: event_name.to_sym)
        end

        after_initialize do
          next unless new_record?

          if reference&.accounting_reference?
            defaults = reference.accounting_reference_config.defaults.entry
            self.book = defaults.book unless book_id || book
            self.currency ||= defaults.currency
            self.description ||= defaults.description
          end
          self.date = defaults&.date || Date.current unless date_came_from_user?
          self.book = ::Accounting::Book.default(self) unless book_id || book
        end
        delegate :currency, to: :book, prefix: true, allow_nil: true
        delegate :period, to: :book
        before_validation { self.currency ||= book_currency }
        before_validation do
          self.reference = reference if !reference_id && reference&.persisted?
          next unless will_save_change_to_reference_id? || will_save_change_to_reference_type?
          next if reference && !reference.accounting_reference?

          self.reference_metadata = reference&.accounting_reference_metadata.deep_dup
        end
        before_save :restore_on_rollback
        before_save(if: :state_will_be_posted?) { self.posted_at = Time.current }
        validates :date, :currency, presence: true
        validates :reference_key, presence: true, uniqueness: {scope: [:reference_type, :reference_id]}, allow_nil: true
        validates :reference, presence: true, unless: -> { reference_key.nil? }
        validate on: :update do
          if will_save_change_to_reference_key? ||
             (reference_key && (will_save_change_to_reference_id? || will_save_change_to_reference_type?))
            errors.add(:reference_key, :fixed)
          end
        end
        # Posting must also check unchanged lines saved in an earlier state.
        validates_associated :amounts
        validate :validate_movement
        with_options if: :posted? do
          validates :debit_amounts, :credit_amounts, presence: true
          validate :validate_balance
        end
        before_save :lock_amount_changes
        after_save { association(:recorded_amounts).reset if association_cached?(:recorded_amounts) }
        after_update { amounts.invalidate_balances if saved_change_to_date? || saved_change_to_state? }

        amount_callback :before_save do |line|
          require_complete_entry(line)
        end
        amount_callback :before_destroy, source: :stored_entry do |line|
          require_complete_entry(line) unless line.destroyed_by_association
        end

        api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            sorts = Array(sort_params).select { |sort| query.klass.ransortable_attributes.include?(sort.to_s.split.first) }
            query.generic_search(search_params, filter_params, sorts)
          end
          query_includes { [:book, {recorded_amounts: {book_account: :account}}] }
          presenter "Accounting::Presenters::Entry"
        end

        grape_api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            sorts = Array(sort_params).select { |sort| query.klass.ransortable_attributes.include?(sort.to_s.split.first) }
            query.generic_search(search_params, filter_params, sorts)
          end
          query_includes { [:book, {recorded_amounts: {book_account: :account}}] }
          presenter "Accounting::Grape::Presenters::Entry"
        end

        validates :metadata, store_model: true
        validates :book, presence: true
        define_generic_ransack_search :description, :state, :currency
      end
    end

    module InstanceMethods
      def state_machine_event_guard_methods_for(event_name = current_state_transition&.event)
        return [] if event_name.blank?

        self.class.methods_annotated_with(:event_guard_of, event_name.to_sym)
      end

      def state_machine_run_event_guards_for_transition(transition = current_state_transition)
        return true if transition.blank?

        arguments = transition.args.dup

        state_machine_event_guard_methods_for(transition.event).all? do |method_name|
          result = smart_send(method_name, arguments)
          result.nil? ? true : result
        end
      end

      def posted?
        self.class.posted_state_values.include?(state)
      end

      def recorded_amounts
        new_record? ? amounts : super.to_a.freeze
      end

      def posted_in_database?
        persisted? && self.class.posted_state_values.include?(state_in_database)
      end

      def stored_reference
        persisted_participant(:reference)
      end

      def stored_book
        persisted_participant(:book)
      end

      def debit(account, amount, **attributes)
        debit_amounts.build(attributes.merge(account: account, amount: amount))
      end

      def credit(account, amount, **attributes)
        credit_amounts.build(attributes.merge(account: account, amount: amount))
      end

      # Each key identifies one occurrence within this Entry. Omitted keys are untouched.
      def assign_amounts(changes)
        existing = amounts.index_by(&:composition_key)
        changes.each do |key, attributes|
          raise ArgumentError, "Expected an amount key" if key.blank?
          line = existing[key.to_s]
          if attributes.nil?
            line&.mark_for_destruction
          elsif line
            line.assign_attributes(attributes.except(:composition_key, :entry, :entry_id))
          else
            side = attributes.fetch(:side).to_sym
            raise ArgumentError, "Expected debit or credit" unless %i[debit credit].include?(side)

            public_send(side, attributes.fetch(:account), attributes.fetch(:amount),
                        **attributes.except(:side, :account, :amount, :entry, :entry_id), composition_key: key.to_s)
          end
        end
      end

      def build_reversal(date: Date.current, description: nil, reference: nil, metadata: {})
        raise ActiveRecord::RecordNotSaved, "Save the original entry first" unless persisted?

        self.class.transaction do
          book = ::Accounting::Book.lock.find(book_id_in_database)
          original = self.class.lock.preload(amounts: {book_account: :account}).find(id)
          raise ActiveRecord::RecordNotSaved, "Only posted entries can be reversed" unless original.posted?

          reversal = self.class.new(book: book, currency: original.currency, date: date, description: description,
                                    reference: reference, metadata: metadata)
          original.amounts.each { |line| line.reverse_into(reversal) }
          reversal
        end
      end

      def reverse!(**attributes)
        self.class.transaction do
          reversal = build_reversal(**attributes)
          reversal.save! if reversal.posted?
          unless reversal.posted_in_database?
            raise ActiveRecord::RecordNotSaved.new("This entry requires approval. Use build_reversal.", reversal)
          end

          reversal
        end
      end

      private

      def validate_movement
        if will_save_change_to_state? && current_state_transition&.to != state
          errors.add(:state, :invalid) unless new_record? && valid_initial_state?
        end
        errors.add(:book, :fixed) if persisted? && will_save_change_to_book_id?
        if reference || reference_id || reference_type
          errors.add(:reference, :invalid) unless reference&.accounting_reference?
        end
        # A filtered eager load can mark a subset as the loaded association.
        if persisted? && amounts.where.not(id: amounts.filter_map(&:id)).exists?
          errors.add(:base, :incomplete_entry)
        end
      end

      def validate_balance
        errors.add(:base, :unbalanced) unless debit_amounts.total == credit_amounts.total
      end

      def valid_initial_state?
        initial = self.class.state_machines.fetch(:state).initial_state(self)
        initial.matches?(state) || (initial.name == :posted && pending?)
      end

      def require_complete_entry(line)
        return if transaction_root_for(self).equal?(self)

        line.errors.add(:base, :incomplete_entry)
        throw :abort
      end

      def restore_on_rollback
        version = lock_version
        previous_state = state_in_database || state
        previous_metadata = (new_record? ? metadata : metadata_in_database).deep_dup if will_save_change_to_state?
        AfterCommitEverywhere.after_rollback(connection: self.class.connection, prepend: true) do
          association(:recorded_amounts).reset if association_cached?(:recorded_amounts)
          self.lock_version = version
          self.state = previous_state
          self.metadata = previous_metadata if previous_metadata
        end
      end

      def lock_amount_changes
        # Rails can skip the parent's UPDATE when only children changed. Include
        # those edits in the Entry's optimistic lock, including removed lines.
        updated_at_will_change! if persisted? && changed_for_autosave?
      end
    end
  end
end
