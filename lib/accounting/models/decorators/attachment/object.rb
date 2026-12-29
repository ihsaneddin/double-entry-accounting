# frozen_string_literal: true

module Accounting
  module Models::Decorators::Attachment::Object
    include ::Plugins.decorators.traits

    def self.included(base)
      raise ArgumentError, "expected Accounting::Attachment" unless base <= ::Accounting::Attachment
      base.include DependencyHooks
      base.extend ClassMethods
      base.include RelationHooks
      base.extend RelationHooks::ClassMethods
      base.inheritable_class_attribute :attachment_name
      base.attachment_name = base.name.demodulize.underscore
      base.eventable_bus_name = :accounting_attachment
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
        super | %w[identifier owner_type target_type created_at]
      end

      def setup(&block)
        instance_exec(&block) if block_given?
      end

      private

      def define_metadata_class(klass = ::Accounting.config.models.attachment.metadata_base_class_constant)
        custom_attributes_definition :metadata, klass, accessor: true, prefix: ""
      end
    end

    module RelationHooks
      extend ActiveSupport::Concern

      included do
        belongs_to :owner, polymorphic: true, inverse_of: :accounting_attachments
        belongs_to :target, polymorphic: true, optional: true, autosave: false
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

        def attachment_relation_name_on_target
          self == base_class ? :accounting_target_attachments : :"accounting_target_attachment_#{attachment_name.to_s.pluralize}"
        end

        def attachment_relation_name_on_owner
          self == base_class ? :accounting_attachments : :"accounting_attachment_#{attachment_name.to_s.pluralize}"
        end

        private

        def define_relations
          attachment_class = self
          ::Accounting::Models::Decorators::AccountingAttachmentTarget.registered_classes.each do |peer|
            peer.setup_accounting_attachment_target_relation_hook { define_target_attachment_relation(attachment_class) }
          end
          ::Accounting::Models::Decorators::AccountingAttachable.registered_classes.each do |peer|
            peer.setup_accounting_attachable_relation_hook { define_owned_attachment_relation(attachment_class) }
          end
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      def accounting_event_participants
        {accounting_attachable: persisted_participant(:owner), accounting_attachment_target: persisted_participant(:target)}
      end

      module ClassMethods
        def inherited(child)
          super
          return unless child.name

          child.attachment_name = child.name.demodulize.underscore
          ::Accounting::Models::Decorators::Attachment::Object << child
        end
      end

      included do
        validates :metadata, store_model: true
        before_validation do
          if owner&.accounting_attachable? && (will_save_change_to_owner_id? || will_save_change_to_owner_type?)
            self.owner_metadata = owner.accounting_attachable_metadata.deep_dup
          end
        end
        before_validation do
          next unless will_save_change_to_target_id? || will_save_change_to_target_type?
          next if target && !target.accounting_attachment_target?

          self.target_metadata = target&.accounting_attachment_target_metadata.deep_dup
        end
        validates :owner, presence: true
        validate do
          errors.add(:owner, :invalid) if owner && !owner.accounting_attachable?
          next unless target || target_id || target_type

          errors.add(:target, :invalid) unless target&.accounting_attachment_target? && target.persisted?
        end
        api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            query.generic_search(search_params, filter_params, sort_params)
          end
          presenter "Accounting::Presenters::Attachment"
        end

        grape_api_resource "accounting", default: true do
          use_api_evaluation true
          query_scope do |query|
            query.generic_search(search_params, filter_params, sort_params)
          end
          presenter "Accounting::Grape::Presenters::Attachment"
        end

        ransacker :identifier do |parent|
          Arel::Nodes::InfixOperation.new("::", parent.table[:id], Arel.sql("text"))
        end
        define_generic_ransack_search :identifier, :owner_type
      end
    end
  end
end
