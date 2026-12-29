# frozen_string_literal: true

# Run separately with PAYMENT_CORE_PATH pointing at a PaymentCore checkout.
ENV["RAILS_ENV"] = "test"
require "logger"
$LOAD_PATH.delete(File.expand_path("../../lib", __dir__)) if ENV["ACCOUNTING_PACKAGE"]
require "accounting"
require "paranoia"
require "active_job/railtie"
require "action_mailer/railtie"
require "payment_core"
require "spec_helper"
require "support/postgres"

ActiveRecord::Base.establish_connection("postgresql:///postgres?host=#{ENV.fetch('ACCOUNTING_TEST_SOCKET')}")
ActiveRecord::Migration.verbose = false
load PaymentCore::Engine.root.join("lib/generators/payment_core/install/templates/migration.rb.tt")
CreatePaymentCoreTables.migrate(:up)
require "rails_helper"

# PaymentCore e9538cc has an Invoice table without a state column or transitions.
# In this host only, the application supplies the entire Invoice workflow.
unless PaymentCore::Invoice.column_names.include?("state")
  ActiveRecord::Base.connection.add_column(:payment_core_invoices, :state, :string)
  PaymentCore::Invoice.reset_column_information
  class HostInvoice < PaymentCore::Invoice
    state_machine :state, initial: :draft do
      event(:issue) { transition draft: :unpaid }
      event(:installment) { transition unpaid: :partially_paid }
      event(:pay) { transition [:unpaid, :partially_paid] => :paid }
      event(:void) { transition [:unpaid, :partially_paid] => :voided }
    end
  end
else
  HostInvoice = PaymentCore::Invoice
end

# A second payment can arrive without changing the invoice state.
ActiveRecord::Base.connection.create_table(:receipts) do |t|
  t.references :invoice, null: false
  t.decimal :amount, null: false
end

class Receipt < ActiveRecord::Base
  belongs_to :invoice, class_name: "SaleDocument"
end

class SaleDocument < HostInvoice
  has_many :receipts, foreign_key: :invoice_id

  def received
    receipts.sum(:amount)
  end

  state_machine :state do
    event :cancel do
      transition [:draft, :unpaid] => :canceled
    end
  end

  accounting_reference do
    defaults do
      entry do
        currency :currency
        description :number
      end
    end

    entries do
      sale do
        attributes { {state: :pending} }
        amounts do
          cash do
            account { Accounting::Account.find_by!(definition_key: "cash") }
            debit :received
            condition { received.positive? }
          end
          due do
            account { Accounting::Account.find_by!(definition_key: "accounts_receivable") }
            debit { total_amount - received }
            condition { total_amount > received }
          end
          income do
            account { Accounting::Account.find_by!(definition_key: "revenue") }
            credit :total_amount
          end
          refundable do
            account { Accounting::Account.find_by!(definition_key: "accounts_payable") }
            credit :received
          end
        end
      end
    end

    effects do
      draft do
        entry :sale
        action :create
        amounts %i[due income]
        callbacks do
          created do
            name :after_create
            condition :draft?
          end
        end
      end
      revise do
        entry :sale
        amounts %i[cash due income]
        callbacks do
          receipt do
            target Receipt
            source :invoice
            name :after_create
            condition { invoice.partially_paid? }
          end
          changed do
            name :after_update
            condition { draft? || (saved_change_to_state? && partially_paid?) }
          end
        end
      end
      settle do
        entry :sale
        amounts %i[cash income]
        event :post
        callbacks do
          paid do
            name :after_update
            condition { saved_change_to_state? && paid? }
          end
        end
      end
      cancel do
        entry :sale
        action :destroy
        callbacks do
          canceled do
            name :after_update
            condition { saved_change_to_state? && canceled? }
          end
        end
      end
      refund_due do
        entry :sale
        amounts %i[cash refundable]
        event :post
        callbacks do
          voided do
            name :after_update
            condition { saved_change_to_state? && voided? }
          end
        end
      end
    end
  end
end

RSpec.describe SaleDocument do
  let(:book) { create(:book) }
  let(:invoice) { described_class.create!(currency: "MYR", number: "A1", total_amount: 100) }
  let(:sale) { invoice.accounting_entry_for(:sale) }

  around do |example|
    original = Accounting.config.models.book.default
    Accounting.config.set_default_book(book)
    example.run
  ensure
    Accounting.config.models.book.default = original
  end

  it "updates the draft, accepts successive receipts and posts the same sale without touching a fee" do
    original = sale.id
    income = sale.amounts.find_by!(composition_key: "income")
    evidence = income.accounting_attachments.create!
    fee = invoice.build_accounting_entry(state: :pending, reference_key: "fee")
    fee.save!
    invoice.update!(total_amount: 120)
    expect(income.reload.amount).to eq(120)
    invoice.issue!
    invoice.receipts.create!(amount: 30)
    invoice.installment!
    cash = sale.reload.amounts.find_by!(composition_key: "cash")
    expect(cash.amount).to eq(30)
    expect(sale.amounts.find_by!(composition_key: "due").amount).to eq(90)
    Receipt.create!(invoice_id: invoice.id, amount: 25)
    expect(cash.reload.amount).to eq(55)
    expect(sale.amounts.find_by!(composition_key: "due").amount).to eq(65)
    expect(sale.reload).not_to be_posted
    invoice.receipts.create!(amount: 65)
    invoice.reload.pay!
    expect(invoice.reload.accounting_entry_for(:sale).id).to eq(original)
    expect(sale.reload).to be_posted
    expect(sale.amounts.ids).to match_array([cash.id, income.id])
    expect(income.reload.accounting_attachments).to include(evidence)
    expect(fee.reload).not_to be_posted
    expect(book.trial_balance).to be_zero
  end

  it "posts cash against the obligation to refund when a partially paid invoice is voided" do
    original = sale.id
    invoice.issue!
    invoice.receipts.create!(amount: 30)
    invoice.installment!
    invoice.reload.void!
    expect(invoice.accounting_entry_for(:sale).id).to eq(original)
    expect(sale.reload).to be_posted
    expect(sale.amounts.pluck(:composition_key, :side, :amount)).to match_array(
      [["cash", "debit", 30], ["refundable", "credit", 30]]
    )
  end

  it "rolls back the triggering receipt when an ancestor closes the accounting date" do
    invoice.issue!
    invoice.receipts.create!(amount: 30)
    invoice.installment!
    parent = create(:book, name: "Consolidated")
    book.update!(parent: parent)
    parent.update!(closings: [{through: sale.date}])
    expect { Receipt.create!(invoice_id: invoice.id, amount: 10) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(invoice.received).to eq(30)
    expect(sale.reload.amounts.find_by!(composition_key: "cash").amount).to eq(30)
  end

  it "removes just the canceled draft using the host's cancel transition" do
    original = sale.id
    other = invoice.build_accounting_entry(state: :pending)
    other.save!
    invoice.cancel!
    expect(Accounting::Entry.exists?(original)).to be(false)
    expect(invoice.reload.accounting_entries).to contain_exactly(other)
  end

  it "rolls back the invoice transition and movement together when posting would be unbalanced" do
    invoice.issue!
    invoice.receipts.create!(amount: 30)
    invoice.installment!
    previous = sale.amounts.order(:id).pluck(:id, :amount)
    expect { invoice.pay! }.to raise_error(StateMachines::InvalidTransition)
    expect(invoice.reload).to be_partially_paid
    expect(sale.reload).not_to be_posted
    expect(sale.amounts.order(:id).pluck(:id, :amount)).to eq(previous)
  end
end

require "support/trade"

ActiveRecord::Base.connection.add_column(:trade_purchases, :price, :decimal)
TradePurchase.reset_column_information

class TradeCustomer
  payment_method_holder name: :name
end

class TradePurchase
  payable do
    quantity 1
    total_amount :price
    total_item_amount :price
    currency "MYR"
  end
end

class PaymentCore::Entries::Charge
  accounting_amount_reference metadata: proc { {number: number} }

  accounting_reference do
    metadata { {number: number, purchase_id: payable_id, buyer_id: payable.buyer_id} if payable.is_a?(TradePurchase) }
    builders do
      entry { |attributes| accounting_entry_trade_entries.build(attributes) }
    end
    entries do
      settlement do
        amounts do
          cash do
            account { Accounting::Account.find_by!(definition_key: "cash") }
            debit :amount
            attributes { {reference: self} }
          end
          applied do
            account { Accounting::Account.find_by!(definition_key: "accounts_receivable") }
            credit :amount
          end
        end
      end
    end
    effects do
      receive_payment do
        entry :settlement
        action :create
        amounts %i[cash applied]
        callbacks do
          succeeded do
            name :after_save
            condition { saved_change_to_state? && succeeded? && payable.is_a?(TradePurchase) }
          end
        end
      end
    end
  end
end

RSpec.describe "One receipt applied to three purchases" do
  let(:book) { create(:book) }

  around do |example|
    previous = Accounting.config.models.book.default
    Accounting.config.set_default_book(book)
    example.run
  ensure
    Accounting.config.models.book.default = previous
  end

  it "attributes only the selected components and keeps an earlier bill after correction" do
    buyer = TradeCustomer.create!(name: "Buyer")
    due = account("accounts_receivable")
    cash = PaymentCore::PaymentMethods::Cash.create!(holder: buyer, active: true, always_available: true, display_name: "Cash")
    components = [100, 60, 40].zip([70, 60, 20]).map.with_index do |(price, paid), index|
      order = buyer.purchases.create!(number: "Order-#{index}", price: price)
      sale = book.entry_trade_entries.build(reference: order)
      sale.debit(due, price)
      sale.credit(account("revenue"), price)
      sale.save!
      PaymentCore::Entries::Charge.new(payment_method: cash, payer: buyer, payable: order, currency: "MYR",
        amount: paid, payment_method_amount: paid, partial: true)
    end
    payment = PaymentCore::Entry.wrap(components, {amount: 150, payer: buyer, currency: "MYR"}) do |charge, _wrapper|
      charge.success!
    end
    expect(payment.errors.full_messages).to be_empty
    expect(payment.reload).to be_succeeded
    expect(payment.components.succeeded.sum(:amount)).to eq(150)
    expect(book.entries.where(reference: payment.components).count).to eq(3)
    expect(book.book_accounts.find_by!(account: due).balance).to eq(50)
    selection = {purchase_ids: components.first(2).map(&:payable_id)}
    history = buyer.trade_amounts(book)
    expect(history.movement_totals(normal_side: :credit).fetch(:balance)).to eq(-50)
    bills = buyer.accounting_statement_selected_purchases
    bill = bills.build(book: book).prepare(**selection)
    expect(bill.balance).to eq(30)
    bill.save!
    first = components.first
    settlement = first.accounting_entry_for(:settlement)
    expect(first.accounting_amounts_through_entries).to match_array(settlement.amounts)
    expect(first.accounting_amounts).to contain_exactly(settlement.debit_amounts.first)
    expect(settlement.credit_amounts.first.reference).to be_nil
    settlement.reverse!
    expect(history.movement_totals(normal_side: :credit).fetch(:balance)).to eq(-120)
    expect(book.book_accounts.find_by!(account: due).balance).to eq(120)
    expect(buyer.trade_amounts(book, **selection).net_movement(normal_side: :debit)).to eq(100)
    expect(bill.reload.balance).to eq(30)
    expect(book.trial_balance).to be_zero
  end
end
