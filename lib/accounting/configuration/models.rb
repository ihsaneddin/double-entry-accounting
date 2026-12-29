# frozen_string_literal: true

module Accounting
  module Configuration
    module Models
      module Book
        mattr_accessor :default
        mattr_accessor :book_account_type
        mattr_accessor :metadata_base_class, default: "Accounting::Attributes::Book"

        def self.metadata_base_class_constant
          metadata_base_class.constantize
        end
      end

      module Account
        mattr_accessor :definitions_path, default: File.expand_path("../../../config/accounts.yml", __dir__)
        mattr_accessor :default_accounts_builder, default: proc {
          transaction do
            ::Accounting::AccountDefinition.load(::Accounting.config.models.account.definitions_path).each do |definition|
              next if exists?(definition_key: definition.definition_key)

              definition.account_class.create_or_find_by!(definition_key: definition.definition_key) do |account|
                account.assign_attributes(definition.attributes)
              end
            end
          end
        }

        def self.default_accounts_builder(&block)
          self.default_accounts_builder = block if block
          @@default_accounts_builder
        end

        mattr_accessor :metadata_base_class, default: "Accounting::Attributes::Account"

        def self.metadata_base_class_constant
          metadata_base_class.constantize
        end
      end

      module BookAccount
        mattr_accessor :balance_caching, default: lambda { |position, calculate, options|
          Rails.cache.fetch(position.balance_cache_key(**options.slice(:from, :to)),
                            expires_in: 1.day, **options.except(:from, :to)) { calculate.call }
        }

        def self.balance_caching(*args, &block)
          if block_given?
            @@balance_caching = block
          elsif args.length == 1 && (args.first.is_a?(Proc) || args.first.is_a?(Method))
            @@balance_caching = args.first
          elsif args.empty?
            return @@balance_caching
          else
            return @@balance_caching.call(*args)
          end
          @@balance_caching
        end

        mattr_accessor :metadata_base_class, default: "Accounting::Attributes::BookAccount"

        def self.metadata_base_class_constant
          metadata_base_class.constantize
        end
      end

      module Reference
        mattr_accessor :metadata_base_class, default: "Accounting::Attributes::Reference"

        def self.metadata_base_class_constant
          metadata_base_class.constantize
        end
      end

      module Entry
        mattr_accessor :posted_states, default: [:posted]
        mattr_accessor :metadata_base_class, default: "Accounting::Attributes::Entry"

        def self.metadata_base_class_constant
          metadata_base_class.constantize
        end
      end

      module Attachment
        mattr_accessor :metadata_base_class, default: "Accounting::Attributes::Attachment"

        def self.metadata_base_class_constant
          metadata_base_class.constantize
        end
      end

      module Amount
        mattr_accessor :metadata_base_class, default: "Accounting::Attributes::Amount"

        def self.metadata_base_class_constant
          metadata_base_class.constantize
        end
      end

      module Statement
        mattr_accessor :metadata_base_class, default: "Accounting::Attributes::Statement"

        def self.metadata_base_class_constant
          metadata_base_class.constantize
        end
      end

      mattr_accessor :book, default: Book
      mattr_accessor :account, default: Account
      mattr_accessor :book_account, default: BookAccount
      mattr_accessor :reference, default: Reference
      mattr_accessor :entry, default: Entry
      mattr_accessor :attachment, default: Attachment
      mattr_accessor :amount, default: Amount
      mattr_accessor :statement, default: Statement
    end
  end
end
