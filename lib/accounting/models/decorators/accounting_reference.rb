# frozen_string_literal: true

module Accounting
  module Models::Decorators::AccountingReference
    include ::Plugins.decorators.registered
    extend ::Plugins::Decorators::ConfigBuilder

    def self.default_options
      {
        metadata: {},
        type: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_") },
        api: plugins_config.build(
          enabled: true,
          path: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_").pluralize },
          finder: proc { |reference_id| find(reference_id) }
        ),
        builders: plugins_config.build(entry: proc { |attributes = {}| accounting_entries.build(attributes) }),
        defaults: plugins_config.build(
          entry: plugins_config.build(book: nil, date: nil, currency: nil, description: nil)
        ),
        entries: plugins_collection_config.build(
          attributes: proc { {} },
          amounts: plugins_collection_config.build(
            account: nil, debit: nil, credit: nil, condition: true, attributes: proc { {} }
          )
        ),
        effects: plugins_collection_config.build(
          entry: nil, amounts: nil, action: :update, attributes: proc { {} }, event: nil, arguments: [], condition: true,
          callbacks: plugins_collection_config.build(
            target: nil, name: nil, source: nil, condition: true, exclusive: false
          )
        ),
        events: plugins_config.build(
          entry: plugins_config.build(created: nil, updated: nil, saved: nil, destroyed: nil),
          amount: plugins_config.build(created: nil, updated: nil, saved: nil, destroyed: nil)
        )
      }
    end

    def self.included(base)
      base.extend ClassMethods
      base.define_method(:accounting_reference?) { self.class.accounting_reference? }
    end

    module ClassMethods
      def accounting_reference?
        false
      end

      def accounting_reference(**options, &block)
        default_opts = ::Accounting::Models::Decorators::AccountingReference.default_options
        ::Accounting::Models::Decorators::AccountingReference.plugins_config.setup(
          self, "accounting_reference_config", options, default_opts,
          method_prefix: "accounting_reference", &block
        )
        include DependencyHooks
        include RelationHooks
        extend RelationHooks::ClassMethods
        include Hooks
        extend Hooks::ClassMethods
        include EntryCallbacks
        include EffectHooks
        extend EffectHooks::ClassMethods
        inheritable_class_attribute :accounting_effect_callbacks unless respond_to?(:accounting_effect_callbacks)
        self.accounting_effect_callbacks ||= Set.new

        setup_accounting_reference_relation_hook do
          define_accounting_reference_entry_relations
          define_accounting_reference_amount_relations
        end
        setup_accounting_reference_effect_hook do
          define_accounting_effect_methods
          define_accounting_effect_callbacks
        end
        Models::Decorators::AccountingReference << self
        define_inheritable_singleton_method(:accounting_reference?) { true }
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
          if ::Accounting::Entry.exists?(reference: self)
            errors.add(:base, :referenced_by_accounting_entries)
            throw :abort
          end
        end

        existing = reflect_on_association(:accounting_entries)
        options = existing&.options || {as: :reference, class_name: "Accounting::Entry", inverse_of: :reference,
                                        autosave: false, validate: false}
        has_many :accounting_entries, existing&.scope, **::Accounting::Models::Extensions::RestrictRemoval.options(**options)
      end

      module ClassMethods
        def setup_accounting_reference_relation_hook(&block)
          instance_exec(&block) if block_given?
        end

        private

        def define_accounting_reference_entry_relations
          ::Accounting::Models::Decorators::Entry::Object.registered_classes.each do |klass|
            define_accounting_reference_entry_relation(klass)
          end
        end

        def define_accounting_reference_entry_relation(klass)
          klass.define_alternative_of_relation(self, relation: :reference) if name
          relation = klass.entry_relation_name_on_accounting_reference
          existing = reflect_on_association(relation)
          return if existing&.extensions&.include?(::Accounting::Models::Extensions::RestrictRemoval)

          options = existing&.options || {as: :reference, class_name: klass.name, inverse_of: :reference,
                                          autosave: false, validate: false}
          has_many relation, existing&.scope, **::Accounting::Models::Extensions::RestrictRemoval.options(**options)
        end

        def define_accounting_reference_amount_relations
          ::Accounting::Models::Decorators::Amount::Object.registered_classes.each do |klass|
            define_accounting_reference_amount_relation(klass)
          end
        end

        def define_accounting_reference_amount_relation(klass)
          relation = klass.amount_relation_name_on_accounting_reference
          return if reflect_on_association(relation)

          has_many relation,
                   through: ::Accounting::Entry.entry_relation_name_on_accounting_reference,
                   source: klass.amount_relation_name_on_entry
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      module ClassMethods
        def inherited(child)
          super
          return unless child.name
          ::Accounting::Models::Decorators::AccountingReference << child
          after_class_defined(child) do
            child.setup_accounting_reference_relation_hook do
              define_accounting_reference_entry_relations
              define_accounting_reference_amount_relations
            end
            child.setup_accounting_reference_effect_hook do
              define_accounting_effect_methods
              define_accounting_effect_callbacks
            end
          end
        end
      end
    end

    module EffectHooks
      extend ActiveSupport::Concern

      module ClassMethods
        def setup_accounting_reference_effect_hook(&block)
          instance_exec(&block) if block_given?
        end

        private

        def define_accounting_effect_methods
          accounting_reference_config.effects.each(resolved: false) do |name, effect, _|
            entry_name = effect.values.fetch(:entry)
            raise ArgumentError, "#{name} requires an accounting entry" if entry_name.blank?
            definition = accounting_reference_config.entries[entry_name]
            raise ArgumentError, "Unknown accounting entry #{entry_name}" unless definition

            action = effect.values[:action]
            raise ArgumentError, "Unknown accounting action #{action}" unless %i[create update destroy].include?(action)
            if action == :destroy && (effect.values[:event] || effect.values[:amounts])
              raise ArgumentError, "A destroyed entry cannot also be composed or transitioned"
            end
            Array(effect.values[:amounts]).each do |key|
              line = definition.amounts[key]
              raise ArgumentError, "Unknown accounting amount #{key}" unless line
              unless line.values[:debit].nil? ^ line.values[:credit].nil?
                raise ArgumentError, "#{key} requires exactly one of debit or credit"
              end
            end

            method_name = :"apply_accounting_#{name}"
            annotations = {accounting_effect: name, accounting_entry: entry_name}
            if method_defined?(method_name) || private_method_defined?(method_name) || protected_method_defined?(method_name)
              annotate_method(method_name, annotations)
            else
              annotate_method(method_name, annotations) do |*args, **context|
                apply_accounting_effect(name, *args, **context)
              end
            end
          end
        end

        def define_accounting_effect_callbacks
          accounting_reference_config.effects.each(resolved: false) do |name, effect, _|
            effect.callbacks.each(resolved: false) do |registration, callback, _|
              options = callback.values
              target = options[:target] || self
              target = target.constantize if target.is_a?(String)
              raise ArgumentError, "#{registration} requires a callback name" unless options[:name]
              key = [name, registration, options[:target]&.to_s]
              next if accounting_effect_callbacks.include?(key)

              unless target.include?(::Plugins::Models::Concerns::RemoteCallbacks)
                target.include(::Plugins::Models::Concerns::RemoteCallbacks)
              end
              callback_for(target, options.fetch(:name), source: options[:source] || proc { self },
                           if: options[:condition], exclusive: options[:exclusive]) do |record|
                public_send(:"apply_accounting_#{name}", record)
              end
              self.accounting_effect_callbacks = accounting_effect_callbacks.dup << key
            end
          end
        end
      end
    end

    module EntryCallbacks
      extend ActiveSupport::Concern

      included do
        define_inheritable_singleton_method :accounting_entry_callback do |*args, &block|
          opts = args.extract_options!
          callback_name = args[0]
          method_name = args[1]
          opts = {source: :reference, if: true, exclusive: false}.merge(opts)
          callback_for(::Accounting::Entry, callback_name, method_name, opts, &block)
        end
      end
    end

    module InstanceMethods
      def build_accounting_entry(**attributes)
        accounting_reference_config.builders.entry(attributes)
      end

      def accounting_entry_for(name)
        accounting_entries.find_by!(reference_key: name.to_s)
      end

      def apply_accounting_effect(name, *args, **context)
        effect = accounting_reference_config.effects[name]
        raise KeyError, "Unknown accounting effect #{name}" unless effect
        return false unless effect_value(effect, :condition, *args, **context)

        key = effect.values.fetch(:entry)
        self.class.transaction do
          entry = effect.values[:action] == :create ? build_named_accounting_entry(key, *args, **context) : accounting_entry_for(key)
          next entry.destroy! if effect.values[:action] == :destroy

          entry.assign_attributes(effect_value(effect, :attributes, *args, **context))
          names = effect.values[:amounts]
          if names
            definition = accounting_reference_config.entries[key]
            entry.assign_amounts(accounting_amount_attributes(definition, names, *args, **context))
          end
          if (event = effect.values[:event])
            entry.class.state_machines.fetch(:state).events.fetch(event)
            entry.public_send(:"#{event}!", *effect_value(effect, :arguments, *args, **context))
          else
            entry.save!
          end
          entry
        end
      end

      private

      # Config#get forwards positional arguments. Let Ruby bind explicit keywords
      # for blocks, including existing blocks that take a final options hash.
      def effect_value(config, key, *args, **context)
        return config.get(key, *args) if context.empty?

        case (callable = config.values[key])
        when Proc then instance_exec(*args, **context, &callable)
        when UnboundMethod then callable.bind_call(self, *args, **context)
        else config.get(key, *args, **context)
        end
      end

      def build_named_accounting_entry(key, *args, **context)
        definition = accounting_reference_config.entries[key]
        entry = build_accounting_entry(**effect_value(definition, :attributes, *args, **context), reference_key: key.to_s)
        unless entry.new_record? && entry.reference == self && entry.reference_key == key.to_s
          raise ArgumentError, "The reference builder must build a new entry with the supplied reference key"
        end
        entry
      end

      def accounting_amount_attributes(definition, names, *args, **context)
        selected = Array(names).map(&:to_sym)
        definition.amounts.keys.index_with do |key|
          line = definition.amounts[key]
          next unless selected.include?(key) && effect_value(line, :condition, *args, **context)

          side = line.values[:debit].nil? ? :credit : :debit
          effect_value(line, :attributes, *args, **context).merge(
            account: effect_value(line, :account, *args, **context),
            side: side.to_s, amount: effect_value(line, side, *args, **context)
          )
        end
      end
    end
  end
end
