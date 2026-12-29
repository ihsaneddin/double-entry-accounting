# frozen_string_literal: true

module Accounting
  module Models::Decorators::Statement::Object
    include ::Plugins.decorators.traits

    def self.included(base)
      raise ArgumentError, "expected Accounting::Statement" unless base <= ::Accounting::Statement
      base.include DependencyHooks
      base.extend ClassMethods
      base.include RelationHooks
      base.extend RelationHooks::ClassMethods
      base.inheritable_class_attribute :statement_name
      base.statement_name = base.name.demodulize.underscore
      base.eventable_bus_name = :accounting_statement
      base.include Hooks
      base.extend Hooks::ClassMethods
      self << base
      base.setup do
        define_metadata_class
        define_relations
        register_cycle_events
      end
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
        super | %w[number created_at]
      end

      def setup(&block)
        instance_exec(&block) if block_given?
      end

      private

      def define_metadata_class(klass = ::Accounting.config.models.statement.metadata_base_class_constant)
        custom_attributes_definition :metadata, klass, accessor: true, prefix: ""
      end
    end

    module RelationHooks
      extend ActiveSupport::Concern

      included do
        belongs_to :consumer, polymorphic: true, optional: true, inverse_of: :accounting_statements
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

        def statement_relation_name_on_book
          self == base_class ? :statements : :"statement_#{statement_name.to_s.pluralize}"
        end

        def statement_relation_name_on_accounting_entity
          self == base_class ? :accounting_statements_through_books : :"accounting_statement_#{statement_name.to_s.pluralize}_through_books"
        end

        def statement_relation_name_on_accounting_statement_consumer
          self == base_class ? :accounting_statements : :"accounting_statement_#{statement_name.to_s.pluralize}"
        end

        private

        def define_consumer_relations
          statement_class = self
          ::Accounting::Models::Decorators::AccountingStatementConsumer.registered_classes.each do |host|
            host.setup_accounting_statement_consumer_relation_hook { define_consumer_statement_relation(statement_class) }
          end
        end

        def define_accounting_entity_relations
          statement_class = self
          ::Accounting::Models::Decorators::AccountingEntity.registered_classes.each do |host|
            host.setup_accounting_entity_relation_hook { define_accounting_entity_statement_relation(statement_class) }
          end
        end

        def define_relations
          define_book_relations
          define_accounting_entity_relations
          define_consumer_relations
        end

        def define_book_relations
          statement_class = self
          ::Accounting::Models::Decorators::Book::Object.registered_classes.each do |peer|
            define_book_relation(peer)
            peer.setup { define_statement_relation(statement_class) }
          end
        end

        def define_book_relation(klass)
          relation = klass.book_relation_name_on_statement
          return if reflect_on_association(relation)
          belongs_to relation, class_name: klass.name, foreign_key: :book_id,
                     optional: klass != klass.base_class, inverse_of: statement_relation_name_on_book
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      def accounting_event_participants
        persisted_participant(:book).accounting_event_participants.merge(
          accounting_statement_consumer: persisted_participant(:consumer)
        )
      end

      module ClassMethods
        def inherited(child)
          super
          return unless child.name

          child.statement_name = child.name.demodulize.underscore
          ::Accounting::Models::Decorators::Statement::Object << child
        end
      end

      included do
        before_destroy prepend: true do
          errors.add(:base, :statement_retained)
          throw :abort
        end
        after_initialize do
          next unless new_record? && !book_id && !book && consumer&.accounting_statement_consumer?

          self.book = consumer.accounting_statement_consumer_config.defaults.statement.book
        end
        before_validation on: :create, unless: :movement_statement? do
          if consumer&.accounting_statement_consumer?
            self.consumer_metadata = consumer.accounting_statement_consumer_metadata.deep_dup
          end
        end
        validate do
          if consumer || consumer_type || consumer_id
            errors.add(:consumer, :invalid) unless consumer&.persisted? && consumer.accounting_statement_consumer?
          end
        end
        validates :data, presence: true
        validate on: :update do
          errors.add(:consumer, :fixed) if will_save_change_to_consumer_id? || will_save_change_to_consumer_type?
          errors.add(:consumer_metadata, :fixed) if consumer_metadata != metadata_in_database&.consumer_metadata
          errors.add(:book, :fixed) if will_save_change_to_book_id?
          errors.add(:created_at, :fixed) if will_save_change_to_created_at?
          errors.add(:number, :fixed) if will_save_change_to_number?
          errors.add(:data, :fixed) if will_save_change_to_data?
        end

        api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            query.generic_search(search_params, filter_params, sort_params)
          end
          presenter "Accounting::Presenters::Statement"
        end

        grape_api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            query.generic_search(search_params, filter_params, sort_params)
          end
          presenter "Accounting::Grape::Presenters::Statement"
        end

        validates :metadata, store_model: true
        validates :book, presence: true
        define_generic_ransack_search :number
      end
    end
  end
end
