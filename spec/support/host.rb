# frozen_string_literal: true

ENV["RAILS_ENV"] = "test"
require "tmpdir"
require "logger"
require "accounting"
if ENV["ACCOUNTING_PACKAGE"] && Accounting::Engine.root.to_s != ENV["ACCOUNTING_PACKAGE"]
  raise "Engine did not load from the packaged gem"
end
require "action_controller/railtie"
require "action_view/railtie"
require "factory_bot_rails"

# The generated host has its own config, migrations, Rails loader and database.
root = Pathname(ENV.fetch("ACCOUNTING_TEST_SOCKET"))
ENV["DATABASE_URL"] = "postgresql:///postgres?host=#{root}"
ActiveRecord::Base.establish_connection(ENV.fetch("DATABASE_URL"))
ActiveRecord::Migration.verbose = false

module AccountingHost
  class Application < Rails::Application
    config.load_defaults 7.0
    config.factory_bot.definition_file_paths = [File.expand_path("../factories", __dir__)]
    config.eager_load = false
    config.cache_classes = ENV["ACCOUNTING_TEST_RELOAD"] != "1"
    config.cache_store = :memory_store
    config.logger = Logger.new(File::NULL)
    config.secret_key_base = SecureRandom.hex(64)
  end
end

AccountingHost::Application.config.root = root
require root.glob("db/migrate/*_create_accounting_tables.rb").fetch(0).to_s
CreateAccountingTables.migrate(:up)
ActiveRecord::Base.connection.create_table(:departments, id: ENV["ACCOUNTING_UUID"] == "1" ? :uuid : :bigint) do |table|
  table.string :name
end
ActiveRecord::Base.connection.create_table(:host_files, id: ENV["ACCOUNTING_UUID"] == "1" ? :uuid : :bigint) do |table|
  table.references :folder, type: ENV["ACCOUNTING_UUID"] == "1" ? :uuid : :bigint
  table.string :filename
end
%i[trade_purchases trade_receipts].each do |table|
  ActiveRecord::Base.connection.create_table(table, id: ENV["ACCOUNTING_UUID"] == "1" ? :uuid : :bigint) do |t|
    t.references(table == :trade_purchases ? :buyer : :purchase, type: ENV["ACCOUNTING_UUID"] == "1" ? :uuid : :bigint)
    t.string :number
  end
end
FileUtils.mkdir_p(root.join("lib/accounting"))
root.join("lib/accounting/host_worker.rb").write(<<~RUBY)
  module Accounting
    class HostWorker < Worker
      def perform(*args)
        self.class.received << args
        super
      end

      class_attribute :received, default: []
    end
  end
RUBY
root.join("lib/accounting/current_position.rb").write(<<~RUBY)
  module Accounting
    class CurrentPosition < BookAccount
      def balance(from: Date.current, **options)
        super
      end
    end
  end
RUBY
root.join("lib/accounting/managed_position.rb").write(<<~RUBY)
  module Accounting
    class ManagedPosition < BookAccount
    end
  end
RUBY
root.join("lib/accounting/managed_book.rb").write(<<~RUBY)
  module Accounting
    class ManagedBook < Book
      self.book_account_type = "Accounting::ManagedPosition"
    end
  end
RUBY
root.join("lib/accounting/machine.rb").write(<<~RUBY)
  module Accounting
    class Machine < Equipment
    end
  end
RUBY
root.join("lib/accounting/equipment.rb").write(<<~RUBY)
  module Accounting
    class Equipment < Accounts::Asset
    end
  end
RUBY
root.join("lib/accounting/adjustment.rb").write(<<~RUBY)
  module Accounting
    class Adjustment < Entry
      state_machine :state, initial: :pending
      event_guard :post do |confirmed: false|
        confirmed
      end
    end
  end
RUBY
root.join("lib/accounting/reviewed_entry.rb").write(<<~RUBY)
  module Accounting
    class ReviewedEntry < Adjustment
      module Verification
        extend ActiveSupport::Concern

        included do
          attribute :verified_at, :datetime
        end
      end

      define_metadata_class patch_store_model_class!(
        base: store_model_klass_of(:metadata), mod: Verification, name: :VerificationMetadata
      )
      self.posted_states += [:verified]

      state_machine :state, initial: :reviewing do
        event :approve do
          transition reviewing: :pending
        end
        event :verify do
          transition [:reviewing, :posted] => :verified
        end
        event :reopen do
          transition verified: :reviewing
        end
      end

      before_state_transition to: :verified do
        metadata.verified_at = Time.current
      end
    end
  end
RUBY
root.join("lib/accounting/voucher.rb").write(<<~RUBY)
  module Accounting
    class Voucher < Entry
      setup { self.posted_states = [:approved] }

      state_machine :state, initial: :draft do
        state :approved, value: "A"
        event :approve do
          transition draft: :approved
        end
        event :reopen do
          transition approved: :draft
        end
      end
    end
  end
RUBY
root.join("lib/accounting/documented_debit.rb").write(<<~RUBY)
  module Accounting
    class DocumentedDebit < Amount
      debit
      validates :accounting_attachments, presence: true, if: :entry_posted?
    end
  end
RUBY
root.join("lib/accounting/receipt.rb").write(<<~RUBY)
  module Accounting
    class Receipt < Entry
    end
  end
RUBY
root.join("lib/accounting/cash_debit.rb").write(<<~RUBY)
  module Accounting
    class CashDebit < Amounts::Debit
    end
  end
RUBY
root.join("lib/accounting/deposit.rb").write(<<~RUBY)
  module Accounting
    class Deposit < Amount
      debit

      def reverse_into(reversal)
        reversal.amount_refunds.build(account: account, amount: amount, currency: currency, book_amount: book_amount)
      end
    end
  end
RUBY
root.join("lib/accounting/refund.rb").write(<<~RUBY)
  module Accounting
    class Refund < Amount
      credit
    end
  end
RUBY
FileUtils.mkdir_p(root.join("app/models"))
if ENV["ACCOUNTING_TEST_RELOAD"] == "1"
  root.join("app/models/journal_reference.rb").write(<<~RUBY)
    class JournalReference < Accounting::Attributes::Reference
      attribute :branch, :string
      validates :branch, exclusion: {in: ["Closed"]}
    end
  RUBY
  Accounting.setup do |config|
    config.models.reference.metadata_base_class = "JournalReference"
  end
end
root.join("app/models/operating_unit.rb").write(<<~RUBY)
  class OperatingUnit < ActiveRecord::Base
    self.abstract_class = true
    class_attribute :deliveries, default: []

    def notifications
      @notifications ||= []
    end

    accounting_entity do
      builders do
        book { |attributes| accounting_book_managed_books.build(attributes) }
      end
      defaults do
        book do
          name { self.name }
          currency "MYR"
        end
      end
      events do
        book do
          created { |record| notifications << [:opened, record.id] }
        end
        entry do
          created { |record| deliveries << [id, :entry, record.id] }
          updated { |record| deliveries << [id, :changed, record.id] }
          destroyed { |record| deliveries << [id, :removed, record.id] }
        end
        amount do
          created { |record| deliveries << [id, :amount, record.id] }
        end
        book_account do
          created { |record| deliveries << [id, :position, record.id] }
        end
        statement do
          created { |record| deliveries << [id, :statement, record.id] }
        end
      end
    end

    accounting_reference metadata: proc { {number: id, branch: name} } do
      builders do
        entry { |attributes| accounting_entry_receipts.build(attributes) }
      end
      defaults do
        entry do
          description { self.name }
        end
      end
      events do
        entry do
          created { |record| notifications << [:created, record.id] }
          updated { |record| notifications << [:updated, record.id] }
          saved { |record| notifications << [:saved, record.id] }
          destroyed { |record| notifications << [:destroyed, record.id] }
        end
        amount do
          created { |record| deliveries << [id, :referenced_amount, record.id] }
        end
      end
    end

    accounting_statement_consumer do
      events do
        statement do
          created { |record| deliveries << [id, :received_statement, record.id] }
        end
      end
    end

    accounting_amount_reference metadata: proc { {description: "Receipt", branch: name} }
    accounting_attachment_target
    accounting_attachable do
      events do
        attachment do
          created { |record| notifications << [:attached, record.id] }
        end
      end
    end

    accounting_entry_callback :validate do |record|
      record.errors.add(:description, :blank) if record.description.blank?
    end
  end
RUBY
root.join("app/models/claim_decision.rb").write(<<~RUBY)
  class ClaimDecision < ActiveRecord::Base
    self.table_name = "departments"
    attr_accessor :claim
  end
RUBY
FileUtils.cp(File.expand_path("expense_claim.rb", __dir__), root.join("app/models/expense_claim.rb"))
root.join("app/models/regional_unit.rb").write(<<~RUBY)
  class RegionalUnit < OperatingUnit
    self.table_name = "departments"
  end
RUBY
Accounting.config.grape_api.draw_callbacks do
  namespace :resources do
    endpoint :entries do
      callback :before do
        header "X-Entry-Reader", "host"
      end
    end
  end
end
Accounting.config.enabled_api = :action_controller
Accounting.config.sidekiq.append_queue = true if ENV["ACCOUNTING_TEST_REDIS"] == "1"
AccountingHost::Application.initialize!

class Department < ActiveRecord::Base
  accounting_entity
  accounting_reference
end

class CostCentre < ActiveRecord::Base
  self.table_name = "departments"
  attr_accessor :company_book

  accounting_entity parent_book: proc { company_book } do
    api do
      path "units"
      finder { |key| find_by!(name: key) }
    end
  end
  accounting_reference metadata: proc { {project: name} } do
    api do
      path "projects"
      finder { |key| find_by!(name: key) }
    end
  end
  accounting_amount_reference do
    api do
      path "allocations"
      finder { |key| find_by!(name: key) }
    end
  end
  accounting_attachment_target do
    api do
      path "parties"
      finder { |key| find_by!(name: key) }
    end
  end
  accounting_attachable metadata: proc { {evidence: name} } do
    api do
      path "documents"
      finder { |key| find_by!(name: key) }
    end
  end
end

class InternalUnit < ActiveRecord::Base
  self.table_name = "departments"
  accounting_entity do
    api { enabled false }
  end
  accounting_reference do
    api { enabled false }
  end
  accounting_amount_reference do
    api { enabled false }
  end
  accounting_attachment_target do
    api { enabled false }
  end
  accounting_attachable do
    api { enabled false }
  end
end
