# frozen_string_literal: true

require "rails_helper"

class SaleInvoice < ActiveRecord::Base
  self.table_name = "trade_purchases"
  class_attribute :lines, default: []
  accounting_reference metadata: proc { {number: number, description: "Invoice"} }
  accounting_amount_reference metadata: proc { {number: number} } do
    events do
      amount do
        created { |line| lines << [id, line.id] }
      end
    end
  end
  accounting_amount_callback :validate do |line|
    line.errors.add(:reference, :invalid) if number.blank?
  end
end

class PaymentEntry < ActiveRecord::Base
  self.table_name = "trade_receipts"
  accounting_amount_reference metadata: proc { {number: number, description: "Payment", receipt: number} }
end

class Accounting::SettlementDebit < Accounting::Amount
  debit
end

RSpec.describe "Amount references" do
  let(:order) { Department.create!(name: "Order") }
  let(:invoice) { SaleInvoice.create!(number: "S1") }
  let(:payment) { PaymentEntry.create!(number: "P1", id: invoice.id) }
  let(:entry) { order.build_accounting_entry(book: create(:book)) }

  it "reads the same fields on different references without following the source records" do
    receipt = invoice.build_accounting_entry(book: entry.book)
    cash = receipt.debit(account("cash"), 25, reference: payment)
    receipt.credit(account("accounts_receivable"), 25)
    receipt.save!
    invoice.update!(number: "S2")
    payment.update!(number: "P2")

    details = [receipt.reload, cash.reload].map(&:reference_metadata)
    expect(details).to all(be_a(Accounting::Attributes::Reference))
    expect(details.map(&:number)).to eq(%w[S1 P1])
    expect(details.map(&:description)).to eq(%w[Invoice Payment])
    expect(details.last.as_json.fetch("receipt")).to eq("P1")
  end

  it "reads existing reference JSON with undeclared fields and no common attributes" do
    line = entry.debit(account("cash"), 25, reference: payment)
    entry.credit(account("capital"), 25)
    entry.save!
    [entry, line].each do |record|
      original = {"document" => {"serial" => "A1"}}
      record.class.where(id: record.id).update_all(
        ["metadata = jsonb_set(metadata, '{reference_metadata}', ?::jsonb)", original.to_json]
      )
      details = record.reload.reference_metadata
      expect(details.number).to be_nil
      expect(details.description).to be_nil
      expect(details.as_json).to include(original)
    end
  end

  it "keeps the order, the two line references and supporting documents independent" do
    sale = order.build_accounting_entry(book: entry.book)
    sale.debit(account("accounts_receivable"), 100, reference: invoice)
    sale.credit(account("revenue"), 100)
    sale.save!
    debit = entry.debit(account("cash"), 25, reference: payment)
    credit = entry.credit(account("accounts_receivable"), 25, reference: invoice)
    credit.accounting_attachments.build(metadata: {note: "Approval"})
    entry.save!
    expect(entry.reload.reference).to eq(order)
    expect(order.accounting_amounts_through_entries).to match_array(sale.amounts + [debit, credit])
    expect(credit.book_account.balance).to eq(75)
    expect(debit.book_account.balance).to eq(25)
    expect(sale.credit_amounts.first.book_account.balance).to eq(100)
    expect(invoice.accounting_amounts_through_entries).to be_empty
    expect(invoice.accounting_amounts).to contain_exactly(sale.debit_amounts.first, credit)
    expect(invoice.accounting_amount_credits).to contain_exactly(credit)
    expect(payment.accounting_amounts).to contain_exactly(debit)
    expect(SaleInvoice.lines).to include([invoice.id, credit.id])
    expect(debit.reload.reference).to eq(payment)
    expect(credit.reload.reference).to eq(invoice)
    expect(credit.accounting_attachments.first.owner).to eq(credit)
    expect(credit.reference_metadata.number).to eq("S1")
    expect(debit.reference_metadata.as_json).to include("receipt" => "P1")
    expect(Accounting::Amount.includes(:reference_of_sale_invoice, :reference_of_payment_entry)
      .find(credit.id).reference_instance).to eq(invoice)
    expect(invoice.destroy).to be(false)
    expect { payment.accounting_amounts.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
    opposite = entry.build_reversal
    expect(opposite.credit_amounts.first.reference).to eq(payment)
    expect(opposite.debit_amounts.first.reference).to eq(invoice)
  end

  it "builds into the entry and captures changes only when the line reference changes" do
    line = invoice.build_accounting_amount(entry: entry, account: account("cash"), side: "debit", amount: 7)
    entry.credit(account("capital"), 7)
    entry.save!
    expect(line).to be_persisted
    invoice.update!(number: "S2")
    expect(Accounting::Amount.find(line.id).reference_metadata.number).to eq("S1")
    line.reference = payment
    entry.save!
    expect(Accounting::Amount.find(line.id).reference_metadata.as_json).to include("receipt" => "P1")
    line.reference = nil
    entry.save!
    expect(Accounting::Amount.find(line.id).reference_metadata).to be_nil
    expect(entry.reload.reference).to eq(order)
  end

  it "resolves later amount subclasses and both sides without borrowing the entry reference" do
    line = entry.amount_settlement_debits.build(account: account("cash"), amount: 9, reference: payment)
    entry.credit(account("capital"), 9)
    entry.save!
    record = PaymentEntry.includes(:accounting_amount_settlement_debits, :accounting_amount_debits,
                                   :accounting_amount_credits).find(payment.id)
    expect(record.accounting_amount_settlement_debits).to contain_exactly(line)
    expect(record.accounting_amount_debits).to contain_exactly(line)
    expect(record.accounting_amount_credits).to be_empty
    expect(entry.credit_amounts.first.reference).to be_nil
  end

  it "requires the line role and runs its own validation callback" do
    line = entry.debit(account("cash"), 3, reference: order)
    entry.credit(account("capital"), 3)
    expect(entry).not_to be_valid
    expect(line.errors[:reference]).to be_present
    line.reference = SaleInvoice.create!
    expect(entry).not_to be_valid
    expect(line.errors[:reference]).to be_present
    line.reference = invoice
    expect(entry).to be_valid
  end
end
