# frozen_string_literal: true

require "rails_helper"

module Accounting
  class BranchRecords < Book
    self.book_name = "purchase"
  end

  class LateVoucher < Entry
    self.entry_name = "purchase"
  end

  class PurchaseLine < Amount
    debit

    def self.amount_relation_name_on_entry
      :purchase_lines
    end

    def self.amount_relation_name_on_book_account
      :purchase_charges
    end

    def self.amount_relation_name_on_book
      :purchase_debits
    end
  end

  class SourceDocument < Attachment
    self.attachment_name = "purchase"
  end
end

class ReportingUnit < ActiveRecord::Base
  self.table_name = "departments"
  accounting_entity
  accounting_reference
  accounting_attachable
end

class ReceiptSource < ActiveRecord::Base
  self.table_name = "departments"

  accounting_reference do
    defaults do
      entry do
        book { Accounting::Book.find_by!(name: name) }
        date { Date.new(2025, 8, 1) }
        currency "USD"
      end
    end
  end
end

RSpec.describe "Inherited participant declarations" do
  let(:unit) { RegionalUnit.create!(name: "North") }
  let(:book) { unit.build_accounting_book }

  it "keeps identically named families independent in either registration order" do
    [CostCentre, ReportingUnit].each do |participant|
      office = participant.create!(name: "Office")
      project = participant.create!(name: "Project")
      book = office.accounting_book_purchases.create!(name: "Branch", currency: "MYR")
      entry = project.accounting_entry_purchases.build(book: book)
      line = entry.purchase_lines.build(account: account("cash"), amount: 15)
      entry.credit(account("capital"), 15)
      entry.save!
      evidence = project.accounting_attachment_purchases.create!
      manual = create(:entry, book: book)
      statement = book.statements.create!(data: {total: 25})

      expect(book).to be_an_instance_of(Accounting::BranchRecords)
      expect(entry).to be_an_instance_of(Accounting::LateVoucher)
      expect(evidence).to be_an_instance_of(Accounting::SourceDocument)
      expect(line.book_account.purchase_charges).to contain_exactly(line)
      expect(book.subtree_purchase_debits).to contain_exactly(line)
      expect(book.entry_purchases).to contain_exactly(entry)

      people = participant.includes(
        :accounting_book_purchases, :accounting_entry_purchases, :accounting_attachment_purchases,
        :accounting_entries_through_books, :accounting_entry_purchases_through_books,
        :accounting_book_accounts_through_books, :accounting_statements_through_books,
        :accounting_amounts_through_entries, :accounting_amounts_through_books,
        :accounting_amount_purchase_lines_through_entries, :accounting_amount_purchase_lines_through_books
      )
      owner = people.find(office.id)
      reference = people.find(project.id)
      expect(owner.accounting_book_purchases).to contain_exactly(book)
      expect(owner.accounting_entries_through_books).to contain_exactly(entry, manual)
      expect(owner.accounting_entry_purchases_through_books).to contain_exactly(entry)
      expect(owner.accounting_book_accounts_through_books).to match_array(book.book_accounts)
      expect(owner.accounting_statements_through_books).to contain_exactly(statement)
      expect(owner.accounting_amounts_through_books).to match_array(entry.amounts + manual.amounts)
      expect(owner.accounting_amount_purchase_lines_through_books).to contain_exactly(line)
      expect(owner.accounting_amounts_through_entries).to be_empty
      expect(reference.accounting_entries_through_books).to be_empty
      expect(reference.accounting_entry_purchases).to contain_exactly(entry)
      expect(reference.accounting_attachment_purchases).to contain_exactly(evidence)
      expect(reference.accounting_amounts_through_entries).to match_array(entry.amounts)
      expect(reference.accounting_amount_purchase_lines_through_entries).to contain_exactly(line)
    end
  end

  it "keeps caller choices ahead of participant defaults and the ambient Book" do
    previous = Accounting.config.models.book.default
    book.save!
    Accounting.config.set_default_book { raise "An explicit Book already exists" }
    [unit, create(:department)].each do |source|
      expect(source.build_accounting_entry(book: book).book).to eq(book)
      expect(source.build_accounting_entry(book_id: book.id).book).to eq(book)
    end
    source = ReceiptSource.create!(name: "Service")
    expect(source.build_accounting_entry(book_id: book.id).book).to eq(book)
    service = create(:book, name: source.name)
    [source.build_accounting_entry, source.accounting_entries.build, Accounting::Entry.new(reference: source)].each do |entry|
      expect([entry.book, entry.date, entry.currency]).to eq([service, Date.new(2025, 8, 1), "USD"])
    end
    manual = source.build_accounting_entry(book: book, date: Date.current, currency: "MYR")
    expect([manual.book, manual.date, manual.currency]).to eq([book, Date.current, "MYR"])
    expect(unit.accounting_books.build.currency).to eq("MYR")
    expect(unit.accounting_books.build(currency: "USD").currency).to eq("USD")
    expect(unit.accounting_entries.build(book: book).description).to eq(unit.name)
    expect(unit.build_accounting_entry(book: book, description: "Other").description).to eq("Other")
  ensure
    Accounting.config.models.book.default = previous
  end

  it "builds through the declared families and preloads each actual participant" do
    expect(book).to be_an_instance_of(Accounting::ManagedBook)
    expect(book.name).to eq("North")
    expect(book).to be_new_record
    book.save!
    receipt = unit.build_accounting_entry(book: book, description: "Sales")
    expect(receipt).to be_an_instance_of(Accounting::Receipt)
    expect(receipt.description).to eq("Sales")
    receipt.debit(account("cash"), 5)
    receipt.credit(account("revenue"), 5)
    attachment = unit.build_accounting_attachment(metadata: {note: "Approved"})
    Accounting::Entry.transaction do
      receipt.save!
      attachment.save!
      expect(unit.notifications).to eq([[:opened, book.id]])
    end
    expect(unit.notifications).to eq([[:opened, book.id], [:created, receipt.id], [:saved, receipt.id],
                                      [:attached, attachment.id]])
    expect(Accounting::Book.includes(:owner_of_regional_unit).find(book.id).owner_instance).to eq(unit)
    expect(Accounting::Entry.includes(:reference_of_regional_unit).find(receipt.id).reference_instance).to eq(unit)
    expect(Accounting::Attachment.includes(:owner_of_regional_unit).find(attachment.id).owner_instance).to eq(unit)
    expect(unit.build_accounting_entry(book: book).description).to eq(unit.name)
    expect(create(:department).build_accounting_entry(book: book)).to be_an_instance_of(Accounting::Entry)
  end

  it "delivers a movement through its own Book and optional reference after commit" do
    parent = RegionalUnit.create!(name: "Company").build_accounting_book
    parent.save!
    book.update!(parent: parent)
    source = RegionalUnit.create!(name: "Project")
    deliveries = RegionalUnit.deliveries = []
    manual = create(:entry, book: book)
    expect(deliveries).to match_array(
      [[unit.id, :entry, manual.id]] +
      manual.amounts.map { |amount| [unit.id, :amount, amount.id] } +
      book.book_accounts.map { |position| [unit.id, :position, position.id] }
    )
    deliveries.clear
    receipt = source.build_accounting_entry(book: book)
    receipt.debit(account("cash"), 3)
    receipt.credit(account("capital"), 3)
    Accounting::Entry.transaction do
      receipt.save!
      expect(deliveries).to be_empty
    end
    expect(parent.subtree_entries).to include(manual, receipt)
    expect(deliveries).to match_array(
      [[unit.id, :entry, receipt.id]] +
      receipt.amounts.flat_map { |line| [[unit.id, :amount, line.id], [source.id, :referenced_amount, line.id]] }
    )
    expect(source.notifications).to eq([[:created, receipt.id], [:saved, receipt.id]])
    deliveries.clear
    receipt.class.transaction do
      receipt.update!(description: "Discard")
      raise ActiveRecord::Rollback
    end
    expect(deliveries).to be_empty
    statement = book.statements.create!(data: {total: 3})
    receipt.update!(description: "Approved")
    receipt.destroy!
    expect(deliveries).to eq([[unit.id, :statement, statement.id], [unit.id, :changed, receipt.id],
                              [unit.id, :removed, receipt.id]])
  end

  it "delivers each committed write to its own participants, even when the next assignment is unsaved" do
    book.save!
    source = RegionalUnit.create!(name: "Project")
    other = RegionalUnit.create!(name: "Other")
    receipt = source.build_accounting_entry(book: book)
    receipt.debit(account("cash"), 3)
    receipt.credit(account("capital"), 3)
    evidence = source.build_accounting_attachment
    deliveries = RegionalUnit.deliveries = []
    Accounting::Entry.transaction do
      receipt.save!
      evidence.save!
      receipt.reference = other
      evidence.owner = other
      book.owner = other
      expect(deliveries).to be_empty
      expect(source.notifications).to be_empty
    end
    expect(other.notifications).to be_empty
    expect(source.notifications).to eq([[:created, receipt.id], [:saved, receipt.id], [:attached, evidence.id]])
    expect(deliveries).to include([unit.id, :entry, receipt.id])
    receipt.amounts.each do |line|
      expect(deliveries).to include([unit.id, :amount, line.id], [source.id, :referenced_amount, line.id])
    end
    expect(receipt.reference).to eq(other)
    expect(receipt.reload.reference).to eq(source)
    expect(evidence.reload.owner).to eq(source)

    source.notifications.clear
    receipt.reference = source
    Accounting::Entry.transaction do
      receipt.update!(reference: other)
      receipt.update!(reference: source)
    end
    expect(other.notifications).to eq([[:updated, receipt.id], [:saved, receipt.id]])
    expect(source.notifications).to eq([[:updated, receipt.id], [:saved, receipt.id]])
  end

  it "uses the persisted participants on destruction even with pending changes" do
    book.save!
    source = RegionalUnit.create!(name: "Project")
    receipt = create(:entry, book: book, reference: source, description: "Receipt")
    events = []
    bus = Accounting::Entry.eventable_bus
    subscriber = bus.subscribe(:accounting_entry, :destroyed) do |event|
      events << [event[:accounting_entity], event[:accounting_reference]]
    end
    book.owner = source
    receipt.reference = unit
    receipt.destroy!
    expect(events).to eq([[unit, source]])
  ensure
    bus.instance(:accounting_entry).unsubscribe(subscriber) if subscriber
  end

  it "invokes the participant rule once on a grandchild and publishes only committed events" do
    book.save!
    movement = unit.accounting_entry_reviewed_entries.build(book: book)
    expect(movement.description).to eq(unit.name)
    movement.description = ""
    expect(movement).not_to be_valid
    expect(movement.errors.details[:description]).to eq([{error: :blank}])
    movement.update!(description: "Review")
    unit.notifications.clear
    movement.class.transaction do
      movement.update!(description: "Discarded")
      raise ActiveRecord::Rollback
    end
    expect(unit.notifications).to be_empty
    movement.update!(description: "Accepted")
    movement.destroy!
    expect(unit.notifications).to eq([[:updated, movement.id], [:saved, movement.id], [:destroyed, movement.id]])
  end
end
