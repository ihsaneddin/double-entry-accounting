# frozen_string_literal: true

module Accounting
  module Models::Decorators::AccountingAttachable
    include ::Plugins.decorators.registered
    extend ::Plugins::Decorators::ConfigBuilder

    def self.default_options
      {
        metadata: {},
        type: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_") },
        api: plugins_config.build(
          enabled: true,
          path: proc { (is_a?(Class) ? name : self.class.name).underscore.tr("/", "_").pluralize },
          finder: proc { |attachable_id| find(attachable_id) }
        ),
        builders: plugins_config.build(attachment: proc { |attributes = {}| accounting_attachments.build(attributes) }),
        events: plugins_config.build(
          attachment: plugins_config.build(created: nil, updated: nil, saved: nil, destroyed: nil)
        )
      }
    end

    def self.included(base)
      base.extend ClassMethods
      base.define_method(:accounting_attachable?) { self.class.accounting_attachable? }
    end

    module ClassMethods
      def accounting_attachable?
        false
      end

      def accounting_attachable(**options, &block)
        default_opts = ::Accounting::Models::Decorators::AccountingAttachable.default_options
        ::Accounting::Models::Decorators::AccountingAttachable.plugins_config.setup(
          self, "accounting_attachable_config", options, default_opts,
          method_prefix: "accounting_attachable", &block
        )
        include DependencyHooks
        include RelationHooks
        extend RelationHooks::ClassMethods
        include Hooks
        extend Hooks::ClassMethods
        include AttachmentCallbacks

        setup_accounting_attachable_relation_hook do
          define_owned_attachment_relations
        end
        Models::Decorators::AccountingAttachable << self
        define_inheritable_singleton_method(:accounting_attachable?) { true }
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
        existing = reflect_on_association(:accounting_attachments)
        options = existing&.options || {as: :owner, class_name: "Accounting::Attachment", inverse_of: :owner, dependent: :destroy}
        # Individual destruction runs the owner's callbacks. Bulk clearing skips them.
        extensions = Array(options[:extend]) | [::Accounting::Models::Extensions::RestrictRemoval]
        has_many :accounting_attachments, existing&.scope, **options.merge(extend: extensions)
        accepts_nested_attributes_for :accounting_attachments, allow_destroy: true, reject_if: :all_blank
      end

      module ClassMethods
        def attachment_owners_relation_name_on_target
          :"accounting_#{name.delete_prefix("Accounting::").underscore.tr("/", "_").pluralize}_through_attachments"
        end

        def setup_accounting_attachable_relation_hook(&block)
          instance_exec(&block) if block_given?
        end

        private

        def define_attachment_target_relation(klass)
          relation = klass.attachment_targets_relation_name_on_owner
          return if reflect_on_association(relation)

          options = ::Accounting::Models::Extensions::RestrictRemoval.options(
            through: :accounting_attachments, source: :target, source_type: klass.base_class.name
          )
          has_many relation, -> { merge(klass.all).distinct }, **options
        end

        def define_owned_attachment_relations
          owner = self
          ::Accounting::Models::Decorators::AccountingAttachmentTarget.registered_classes.each do |target|
            define_attachment_target_relation(target)
            target.setup_accounting_attachment_target_relation_hook { define_attachment_owner_relation(owner) } if name
          end
          ::Accounting::Models::Decorators::Attachment::Object.registered_classes.each do |klass|
            define_owned_attachment_relation(klass)
          end
        end

        def define_owned_attachment_relation(klass)
          klass.define_alternative_of_relation(self, relation: :owner) if name
          relation = klass.attachment_relation_name_on_owner
          return if reflect_on_association(relation)
          has_many relation, as: :owner, class_name: klass.name, inverse_of: :owner,
                   extend: [::Plugins::Models::Extensions::Association::HasManyStiBuildersPatch.call(klass.name),
                            ::Accounting::Models::Extensions::RestrictRemoval]
          accepts_nested_attributes_for relation, allow_destroy: true, reject_if: :all_blank
        end
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      module ClassMethods
        def inherited(child)
          super
          return unless child.name
          ::Accounting::Models::Decorators::AccountingAttachable << child
          after_class_defined(child) do
            child.setup_accounting_attachable_relation_hook do
              define_owned_attachment_relations
            end
          end
        end
      end
    end

    module AttachmentCallbacks
      extend ActiveSupport::Concern

      included do
        define_inheritable_singleton_method :accounting_attachment_callback do |*args, &block|
          opts = args.extract_options!
          callback_name = args[0]
          method_name = args[1]
          opts = {source: :owner, if: true, exclusive: false}.merge(opts)
          callback_for(::Accounting::Attachment, callback_name, method_name, opts, &block)
        end
      end
    end

    module InstanceMethods
      def build_accounting_attachment(**attributes)
        accounting_attachable_config.builders.attachment(attributes)
      end
    end
  end
end
