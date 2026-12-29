# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Book and Entry ownership" do
  before do
    @book = create(:book)
    @cash = account("cash")
    @revenue = account("revenue")
    @day = Date.new(2026, 2, 28)
  end

  def movement
    entry = @book.entries.new(date: @day)
    entry.debit(@cash, 20)
    entry.credit(@revenue, 20)
    entry
  end

  it "delivers the change for each save even when the same entry changes twice before commit" do
    entry = movement
    entry.save!
    bus = Accounting::Entry.eventable_bus
    changes = []
    subscriber = bus.subscribe(:accounting_entry, :updated) do |event|
      changes << event[:changes].fetch("description") if event[:object].id == entry.id
    end
    Accounting::Entry.transaction do
      entry.update!(description: "First")
      entry.update!(description: "Second")
      expect(changes).to be_empty
    end
    expect(changes).to eq([[nil, "First"], ["First", "Second"]])
  ensure
    bus.instance(:accounting_entry).unsubscribe(subscriber) if subscriber
  end

  it "retains associations prepared before a parent received its ID without saving them for it" do
    project = CostCentre.new(name: "Project")
    book = project.build_accounting_book(name: "Sales", currency: "MYR")
    receipt = project.build_accounting_entry(book: book, state: "pending")
    statement = book.statements.build(data: {rows: []})
    cash = Accounting::Accounts::Asset.new(name: "Till")
    position = book.book_accounts.build(account: cash)
    project.save!
    expect([book, receipt]).to all(be_new_record)
    book.save!
    cash.save!
    expect([position, statement, receipt]).to all(be_new_record)
    position.save!
    statement.save!
    receipt.save!
    expect(book.reload.owner).to eq(project)
    expect(receipt.reload.reference).to eq(project)
    expect(receipt.metadata.reference_metadata.as_json).to include("project" => "Project")
    expect(receipt.book).to eq(book)
    expect(statement.reload.book).to eq(book)
    expect(position.reload.book).to eq(book)
    expect(position.account).to eq(cash)
  end

  it "requires a saved Book even for a pending entry, and lets the caller retry" do
    book = build(:book)
    entry = book.entries.build(state: "pending")
    expect(entry.save).to be(false)
    expect(entry.errors.of_kind?(:book, :unsaved_book)).to be(true)
    book.save!
    expect(entry).to be_new_record
    entry.save!
    expect(entry.reload.book).to eq(book)
  end

  it "rejects a missing closing collection instead of persisting a book that cannot govern writes" do
    expect(@book.update(closings: nil)).to be_falsey
    expect(@book.reload.closings).to be_empty
    expect(movement.save).to be(true)
  end

  it "keeps preparing a movement separate from renaming or closing its Book" do
    prepared = movement
    retained = @book.statements.build(data: {amount: 20})
    @book.update!(name: "Central")
    expect(prepared).to be_new_record
    expect(retained).to be_new_record
    expect(@book.entries.count).to eq(0)
    expect(@book.book_accounts.count).to eq(0)

    unfinished = @book.entry_receipts.build(date: @day)
    unfinished.debit(@cash, 30)
    @book.update!(closings: [{through: @day}])
    expect(unfinished).to be_new_record
    expect(prepared.save).to be(false)
    expect(prepared.errors.of_kind?(:date, :closed)).to be(true)
    expect(@book.reload.entries).to be_empty
  end

  it "keeps a participant edit separate from saving its prepared accounting records" do
    unit = RegionalUnit.create!(name: "Project")
    candidate = unit.build_accounting_book
    receipt = unit.build_accounting_entry(book: @book)
    receipt.debit(@cash, 20)
    receipt.credit(@revenue, 20)
    unit.update!(name: "Renamed")
    expect(candidate).to be_new_record
    expect(receipt).to be_new_record
    expect(@book.entries.count).to eq(0)
    receipt.save!
    expect(@book.account_assets.balance).to eq(20)
  end

  it "both halves of position identity" do
    other = create(:book, name: "South")
    entry = movement
    line = entry.amounts.detect(&:debit?)
    line.book_account = other.book_accounts.create!(account: @cash)
    expect(entry.save).to be_falsey
    wrong = @book.book_accounts.create!(account: @revenue)
    expect { line.book_account = wrong }.to raise_error(ArgumentError)
    expect { line.book_account_id = wrong.id }.to raise_error(ArgumentError)
    line.account = @cash
    entry.save!
    expect(line.reload.book_account.account).to eq(@cash)
    expect(@book.book_accounts.new(account: @cash)).not_to be_valid
    expect(line.book_account.update(account: @revenue)).to be_falsey
    expect(entry.update(book: other)).to be_falsey
  end

  it "an unsaved reassignment cannot move the persisted position" do
    south = create(:book, name: "South")
    wrong_book = south.book_accounts.create!(account: @cash)
    wrong_book.book = @book
    wrong_account = @book.book_accounts.create!(account: account("expense"))
    wrong_account.account = @cash
    [wrong_book, wrong_account].each do |position|
      entry = movement
      entry.amounts.detect(&:debit?).book_account = position
      expect(entry.save).to be_falsey
    end
    expect(@book.entries.reload).to be_empty
    expect(@book.trial_balance).to eq(0)
    expect(south.trial_balance).to eq(0)
  end

  it "destruction consults the persisted owners" do
    entry = movement
    entry.save!
    @book.update!(closings: [{through: @day}])
    line = entry.amounts.first
    line.entry = nil
    expect(line.destroy).to be_falsey
    entry.book = create(:book, name: "Open")
    expect(entry.destroy).to be_falsey
    entry.reload.book = nil
    expect(entry.destroy).to be_falsey
    expect(entry.reload.amounts.count).to eq(2)
    expect(@book.account_assets.balance).to eq(20)
    expect(@book.trial_balance).to eq(0)
  end

  it "invalid amounts" do
    [0, -1, nil, "bad"].each do |value|
      entry = movement
      entry.debit(@cash, value)
      entry.credit(@revenue, value)
      expect(entry.save).to be_falsey, value.inspect
    end
    expect(@book.book_accounts).to be_empty
    expect(@book.entries.new(date: @day).save).to be_falsey
  end

  it "reducing an open entry requires balanced change" do
    entry = movement
    entry.save!
    entry.reload
    entry.amounts.load.first.amount = 11
    expect(entry.save).to be_falsey
    entry.amounts.last.amount = 11
    entry.save!
    expect(entry.amounts.reload.pluck(:amount)).to eq([11, 11])
    position = entry.amounts.first.book_account
    expect(position.cached_balance(to: @day)).to eq(11)
    entry.update!(date: @day.next_day)
    expect(position.cached_balance(to: @day)).to eq(0)
    entry.destroy!
    expect(position.cached_balance).to eq(0)
    expect(@book.book_accounts.count).to eq(2)
  end

  it "refuses a balanced-looking correction from a filtered view of a sale" do
    entry = @book.entries.build
    cash = entry.debit(@cash, 80)
    entry.debit(account("accounts_receivable"), 20)
    revenue = entry.credit(@revenue, 100)
    entry.save!
    subset = Accounting::Entry.includes(:amounts)
      .where(accounting_amounts: {id: [cash.id, revenue.id]}).find(entry.id)
    expect(subset.amounts.length).to eq(2)
    context = {resource_context: "accounting"}
    rails = Accounting::Presenters::Entry.new(subset, params: context).serializable_hash
    grape = Accounting::Grape::Presenters::Entry.represent(subset, root: false, locals: context).as_json
    [rails, grape].each do |payload|
      expect(payload.deep_stringify_keys.fetch("amounts").length).to eq(3)
    end
    expect(subset.recorded_amounts).to be_frozen
    expect(subset.recorded_amounts).to all(be_readonly)
    expect(subset.amounts.length).to eq(2)
    subset.debit_amounts.first.amount = 100
    expect(subset.save).to be(false)
    expect(subset.errors.of_kind?(:base, :incomplete_entry)).to be(true)
    expect(cash.book_account.cached_balance).to eq(80)
    expect(@book.trial_balance).to be_zero
    entry.reverse!
    expect(cash.book_account.cached_balance).to be_zero
    expect(@book.account_revenues.balance).to be_zero
  end

  it "refreshes the recorded projection after edits and rollback without replacing proposed lines" do
    entry = movement
    entry.save!
    expect(entry.recorded_amounts.map(&:amount)).to eq([20, 20])
    entry.amounts.each { |line| line.amount = 25 }
    expect(entry.recorded_amounts.map(&:amount)).to eq([20, 20])
    entry.save!
    expect(entry.recorded_amounts.map(&:amount)).to eq([25, 25])
    Accounting::Entry.transaction do
      entry.amounts.each { |line| line.amount = 30 }
      entry.save!
      expect(entry.recorded_amounts.map(&:amount)).to eq([30, 30])
      raise ActiveRecord::Rollback
    end
    expect(entry.recorded_amounts.map(&:amount)).to eq([25, 25])
  end

  it "removes unsaved lines from the whole movement and protects stored lines from bulk removal" do
    entry = movement
    entry.debit_amounts.clear
    expect(entry.amounts.map(&:side)).to eq(["credit"])
    expect(entry.save).to be(false)
    entry.debit(@cash, 20)
    entry.save!
    expect { entry.amounts.clear }.to raise_error(ActiveRecord::RecordNotSaved)
    expect { entry.credit_amounts.delete_all }.to raise_error(ActiveRecord::RecordNotSaved)
    expect(entry.reload.debit_amounts.total).to eq(20)
    expect(entry.credit_amounts.total).to eq(20)
    expect(@book.trial_balance).to be_zero
  end

  it "rollback and cache" do
    entry = movement
    entry.save!
    position = entry.amounts.first.book_account
    expect(position.cached_balance).to eq(20)
    Accounting::Entry.transaction do
      movement.save!
      expect(position.cached_balance).to eq(40)
      raise ActiveRecord::Rollback
    end
    expect(position.cached_balance).to eq(20)
    expect(position.balance).to eq(20)
  end

  it "stale book cannot accept closed entry" do
    entry = movement
    Accounting::Book.find(@book.id).update!(closings: [{through: @day}])
    expect(entry.save).to be_falsey
    expect(@book.book_accounts).to be_empty
    @book.reload.update!(closings: [])
    entry.save!
  end

  it "first movement uses the books current unit" do
    entry = movement
    current = Accounting::Book.find(@book.id)
    current.update!(currency: "USD")

    expect(entry.save).to be_falsey
    expect(entry.errors[:book]).to be_present
    expect(current.entries).to be_empty
    expect(current.book_accounts).to be_empty

    @book.reload
    rebuilt = movement
    rebuilt.save!
    expect(rebuilt.currency).to eq("USD")
    expect(rebuilt.amounts.distinct.pluck(:currency)).to eq(["USD"])
    expect(current.update(currency: "MYR")).to be_falsey
    expect(current.reload.currency).to eq("USD")
  end

  it "attachment belongs to one occurrence" do
    entry = movement
    entry.accounting_attachments.build(metadata: {note: "receipt"})
    line = entry.amounts.detect(&:debit?)
    line.accounting_attachments.build(metadata: {note: "serial"})
    entry.save!
    records = Accounting::Attachment.where(id: [entry.accounting_attachments.first.id, line.accounting_attachments.first.id])
      .includes(owner_of_entry: :book, owner_of_amount: :book_account)
    expect(records.map(&:owner_instance).sort_by { |owner| owner.class.name }).to eq([entry, line].sort_by { |owner| owner.class.name })
    expect(entry.reference).to be_nil
    expect(line.reload.reference).to be_nil
    entry.destroy!
    expect(records.reload).to be_empty
  end
end
