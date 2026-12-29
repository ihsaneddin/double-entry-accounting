# frozen_string_literal: true

require "rails_helper"

class ReportSubject < ActiveRecord::Base
  self.table_name = "departments"
  has_many :accounting_entries, -> { where(description: "Visible") }, as: :reference,
           class_name: "Accounting::Entry", inverse_of: :reference
  accounting_reference
end

class Accounting::SignedDocument < Accounting::Attachment
  before_destroy { throw :abort if metadata.as_json["note"] == "Retained" }
end

RSpec.describe "Accounting relationship lifecycle" do
  let(:owner) { Department.create!(name: "Workshop") }
  let(:book) { owner.accounting_book_managed_books.create!(name: "Cash desk", currency: "MYR") }
  let(:cash) { account("cash") }

  it "respects an Attachment's destruction rules on both the movement and its lines" do
    entry = create(:entry, book: book, state: :pending)
    [entry, entry.amounts.first].each do |record|
      signed = record.accounting_attachment_signed_documents.create!(metadata: {note: "Retained"})
      expect { record.accounting_attachments.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
      expect { record.accounting_attachment_signed_documents.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
      expect(signed.destroy).to be(false)
      expect(Accounting::Entry.find(entry.id).destroy).to be(false)
      expect(record.accounting_attachments.reload).to contain_exactly(signed)
      signed.update!(metadata: {note: "Released"})
      record.accounting_attachments.destroy(signed)
      expect(record.accounting_attachments.reload).to be_empty
      record.accounting_attachments.create!
    end
    expect { entry.reload.destroy! }.to change(Accounting::Attachment, :count).by(-2)
  end

  it "keeps a complete movement behind every position reader, including a closed and cached movement" do
    entry = book.entries.build
    line = entry.amount_deposits.build(account: cash, amount: 10)
    entry.credit(account("capital"), 10)
    entry.save!
    position = line.book_account
    expect(position.cached_balance).to eq(10)
    version = position.reload.balance_version
    book.update!(closings: [{through: entry.date}])
    [position.amounts, position.debit_amounts, position.amount_deposits].each do |reader|
      expect { reader.delete(line) }.to raise_error(ActiveRecord::DeleteRestrictionError)
      expect { reader.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
      expect { reader.replace([]) }.to raise_error(ActiveRecord::DeleteRestrictionError)
    end
    expect(line.reload.book_account).to eq(position)
    expect(position.reload.balance_version).to eq(version)
    expect(position.balance).to eq(10)
    expect(position.cached_balance).to eq(10)
    expect(entry.reload.amounts.count).to eq(2)
    expect(book.trial_balance).to be_zero
  end

  it "does not let a chart projection erase an established participation with no remaining lines" do
    entry = create(:entry, book: book)
    position = entry.debit_amounts.first.book_account
    entry.destroy!
    expect(position.reload.balance).to be_zero
    expect { book.accounts.delete(cash) }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { book.account_assets.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { cash.books.delete(book) }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect(position.destroy).to be(false)
    expect(book.book_account_for(cash.id)).to eq(position)
  end

  it "requires an owner change to go through the Book, even before its first posting" do
    original = book.id
    expect { owner.accounting_books.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { owner.accounting_book_managed_books.delete(book) }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect(owner.destroy).to be(false)
    expect(book.reload.owner).to eq(owner)
    successor = Department.create!(name: "Successor")
    book.update!(owner: successor)
    owner.destroy!
    expect(successor.accounting_books.sole.id).to eq(original)
  end

  it "preserves reference identity when a source's own collection hides a movement" do
    subject = ReportSubject.create!
    hidden = create(:entry, book: book, reference: subject, description: "Hidden")
    visible = create(:entry, book: book, reference: subject, description: "Visible")
    expect(subject.accounting_entries).to contain_exactly(visible)
    expect { subject.accounting_entries.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
    visible.update!(reference: nil)
    expect(subject.accounting_entries.reload).to be_empty
    expect(subject.destroy).to be(false)
    expect(hidden.reload.reference).to eq(subject)
    hidden.update!(reference: nil)
    expect(subject.destroy!).to be_destroyed
    expect(visible.reload.reference).to be_nil
  end

  it "keeps a named pending movement addressable until its own cancellation" do
    source = Department.create!
    entry = source.accounting_entry_receipts.create!(book: book, state: :pending, reference_key: "sale")
    expect { source.accounting_entries.delete(entry) }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { source.accounting_entry_receipts.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect(source.accounting_entry_for(:sale)).to eq(entry)
    entry.destroy!
    expect(source.destroy!).to be_destroyed
    expect(book.reload.entries).to be_empty
  end

  it "does not turn a configured Account into a new identity at the next initialization" do
    original = cash.id
    cash.definition_key = nil
    expect(cash.destroy).to be(false)
    Accounting::Account.instance_exec(&Accounting.config.models.account.default_accounts_builder)
    expect(account("cash").id).to eq(original)
  end

  it "retains an issued selection independently of the live movement and Book period" do
    entry = create(:entry, book: book)
    statement = book.statements.create!(number: "A1", data: {ids: [entry.id]})
    entry.destroy!
    book.update!(period: {from: Date.current.next_day})
    expect(statement.destroy).to be(false)
    expect { book.statements.destroy(statement) }.to raise_error(ActiveRecord::RecordNotDestroyed)
    expect(statement.reload.data.fetch("ids")).to eq([entry.id])
  end
end
