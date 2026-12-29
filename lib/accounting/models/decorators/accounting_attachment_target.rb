# frozen_string_literal: true

module Accounting
  module Models::Decorators::AccountingAttachmentTarget
    include ::Plugins.decorators.registered
    extend ::Plugins::Decorators::ConfigBuilder

    def self.default_options
      {
        metadata: {},
        type: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_") },
        api: plugins_config.build(
          enabled: true,
          path: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_").pluralize },
          finder: proc { |attachment_target_id| find(attachment_target_id) }
        ),
        builders: plugins_config.build(attachment: proc { |attributes = {}| accounting_target_attachments.build(attributes) }),
        events: plugins_config.build(
          attachment: plugins_config.build(created: nil, updated: nil, saved: nil, destroyed: nil)
        )
      }
    end

    def self.included(base)
      base.extend ClassMethods
      base.define_method(:accounting_attachment_target?) { self.class.accounting_attachment_target? }
    end

    module ClassMethods
      def accounting_attachment_target?
        false
      end

      def accounting_attachment_target(**options, &block)
        default_opts = ::Accounting::Models::Decorators::AccountingAttachmentTarget.default_options
        ::Accounting::Models::Decorators::AccountingAttachmentTarget.plugins_config.setup(
          self, "accounting_attachment_target_config", options, default_opts,
          method_prefix: "accounting_attachment_target", &block
        )
        include DependencyHooks
        include RelationHooks
        extend RelationHooks::ClassMethods
        include Hooks
        extend Hooks::ClassMethods
        include AttachmentCallbacks

        setup_accounting_attachment_target_relation_hook do
          define_target_attachment_relations
        end
        Models::Decorators::AccountingAttachmentTarget << self
        define_inheritable_singleton_method(:accounting_attachment_target?) { true }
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
          if ::Accounting::Attachment.exists?(target: self)
            errors.add(:base, :linked_by_accounting_attachments)
            throw :abort
          end
        end

        existing = reflect_on_association(:accounting_target_attachments)
        options = existing&.options || {as: :target, class_name: "Accounting::Attachment", inverse_of: :target,
                                        autosave: false, validate: false}
        has_many :accounting_target_attachments, existing&.scope, **::Accounting::Models::Extensions::RestrictRemoval.options(**options)
      end

      module ClassMethods
        def attachment_targets_relation_name_on_owner
          :"accounting_attached_#{name.underscore.tr("/", "_").pluralize}"
        end

        def setup_accounting_attachment_target_relation_hook(&block)
          instance_exec(&block) if block_given?
        end

        private

        def define_attachment_owner_relation(klass)
          relation = klass.attachment_owners_relation_name_on_target
          return if reflect_on_association(relation)

          options = ::Accounting::Models::Extensions::RestrictRemoval.options(
            through: :accounting_target_attachments, source: :owner, source_type: klass.base_class.name
          )
          has_many relation, -> { merge(klass.all).distinct }, **options
        end

        def define_target_attachment_relations
          target = self
          ::Accounting::Models::Decorators::AccountingAttachable.registered_classes.each do |owner|
            define_attachment_owner_relation(owner)
            owner.setup_accounting_attachable_relation_hook { define_attachment_target_relation(target) } if name
          end
          ::Accounting::Models::Decorators::Attachment::Object.registered_classes.each do |klass|
            define_target_attachment_relation(klass)
          end
        end

        def define_target_attachment_relation(klass)
          klass.define_alternative_of_relation(self, relation: :target) if name
          relation = klass.attachment_relation_name_on_target
          existing = reflect_on_association(relation)
          return if existing&.extensions&.include?(::Accounting::Models::Extensions::RestrictRemoval)

          options = existing&.options || {as: :target, class_name: klass.name, inverse_of: :target,
                                          autosave: false, validate: false}
          scope = existing&.scope || reflect_on_association(:accounting_target_attachments).scope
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
          ::Accounting::Models::Decorators::AccountingAttachmentTarget << child
          after_class_defined(child) do
            child.setup_accounting_attachment_target_relation_hook do
              define_target_attachment_relations
            end
          end
        end
      end
    end

    module AttachmentCallbacks
      extend ActiveSupport::Concern

      included do
        define_inheritable_singleton_method :accounting_target_attachment_callback do |*args, &block|
          opts = args.extract_options!
          callback_name = args[0]
          method_name = args[1]
          opts = {source: :target, if: true, exclusive: false}.merge(opts)
          callback_for(::Accounting::Attachment, callback_name, method_name, opts, &block)
        end
      end
    end

    module InstanceMethods
      def build_accounting_target_attachment(**attributes)
        accounting_attachment_target_config.builders.attachment(attributes)
      end
    end
  end
end
