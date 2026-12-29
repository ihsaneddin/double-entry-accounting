# frozen_string_literal: true

require "rails_helper"

class Accounting::NonCashPosition < Accounting::BookAccount
  validate { errors.add(:account, :invalid) if account&.definition_key == "cash" }
end

class Accounting::NonCashBook < Accounting::Book
  self.book_account_type = "Accounting::NonCashPosition"
end

RSpec.describe "Host extensions" do
  it "respects the selected position's own validation before considering the movement complete" do
    owner = Accounting::NonCashBook.create!(name: "Receivables", currency: "MYR")
    entry = build(:entry, book: owner)
    expect(entry).not_to be_valid
    expect(entry.debit_amounts.first.book_account.errors.of_kind?(:account, :invalid)).to be(true)
    expect(entry.save).to be(false)
    expect(owner.entries.count).to eq(0)
    expect(owner.book_accounts).to be_empty

    entry.debit_amounts.first.account = account("accounts_receivable")
    entry.save!
    expect(entry.reload.amounts.map(&:book_account)).to all(be_an_instance_of(Accounting::NonCashPosition))
    expect(owner.account_assets.balance).to eq(10)
  end

  it "carries the Book's position choice into builders and rejects incompatible direct joins" do
    owner = Accounting::NonCashBook.create!(name: "Receivables", currency: "MYR")
    cash = account("cash")
    candidate = owner.book_accounts.build(account: cash)
    expect(candidate).to be_an_instance_of(Accounting::NonCashPosition)
    expect(candidate).not_to be_valid
    expect { owner.accounts << cash }.to raise_error(ActiveRecord::RecordInvalid)
    expect { cash.books << owner }.to raise_error(ActiveRecord::RecordInvalid)
    expect(owner.reload.book_accounts).to be_empty
    expect(owner.book_accounts.create!(account: account("capital"))).to be_an_instance_of(Accounting::NonCashPosition)
  end

  it "uses the participant's parent unless a book supplies its own" do
    centre = CostCentre.create!(name: "Operations", company_book: create(:book))
    branch = centre.accounting_book_managed_books.create!(name: "Branch", currency: "MYR")
    other = centre.accounting_books.create!(name: "Other", currency: "MYR", parent: branch)
    expect(branch.reload.parent).to eq(centre.company_book)
    expect(other.reload.parent).to eq(branch)
    expect(centre.company_book.descendant_books).to contain_exactly(branch, other)
  end

  it "keeps the participant's original details separate from the record's own details" do
    centre = CostCentre.create!(name: "Operations")
    document = centre.accounting_attachments.create!(metadata: {note: "Approval"})
    entry = centre.accounting_entry_receipts.build(book: create(:book), metadata: nil)
    entry.debit(account("cash"), 8)
    entry.credit(account("revenue"), 8)
    entry.save!

    centre.update!(name: "Later")
    entry.update!(description: "Amendment")
    document.save!
    expect(entry.reload.reference_instance).to eq(centre)
    expect(entry.metadata.reference_metadata.as_json).to include("project" => "Operations")
    expect(document.reload.metadata.owner_metadata).to eq("evidence" => "Operations")
    expect(document.metadata.as_json.fetch("note")).to eq("Approval")
    entry.update!(reference: nil)
    expect(entry.reload.metadata.reference_metadata).to be_nil
  end

  it "creates the book's selected position type only for new account participation" do
    book = Accounting::ManagedBook.create!(name: "Branch", currency: "MYR")
    existing = book.book_accounts.create!(account: account("cash"))
    movement = build(:entry, book: book)
    expect(movement).to be_valid
    expect(movement.debit_amounts.first.book_account).to eq(existing)
    candidate = movement.credit_amounts.first.book_account
    expect(candidate).to be_an_instance_of(Accounting::ManagedPosition)
    expect(candidate).to be_new_record
    expect(book.book_accounts).to contain_exactly(existing)
    expect(book.book_accounts.count).to eq(1)
    movement.save!
    expect(candidate).to be_persisted
    expect(candidate.reload.balance_version).to eq(1)
    create(:entry, book: book)

    expect(book.book_accounts.size).to eq(2)
    expect(existing.reload.balance).to eq(20)
    expect(existing).to be_an_instance_of(Accounting::ManagedPosition)
    expect(book.book_account_managed_positions).to contain_exactly(existing, candidate)
    expect(book.trial_balance).to be_zero
    expect(create(:entry).amounts.first.book_account).to be_an_instance_of(Accounting::BookAccount)
  end

  it "declared participant and host models" do
    department = create(:department)
    owner = department.accounting_books.create!(name: "North", currency: "MYR")
    entry = owner.public_send(Accounting::Receipt.entry_relation_name_on_book)
      .new(reference: department, date: Date.current, description: "Ticket sales")
    line = entry.public_send(Accounting::CashDebit.amount_relation_name_on_entry)
      .build(account: account("cash"), amount: 35)
    entry.credit(account("revenue"), 35)
    entry.save!
    expect(line).to be_an_instance_of(Accounting::CashDebit)
    expect(department.accounting_entries.first).to be_an_instance_of(Accounting::Receipt)
    expect(entry.reload.reference_instance).to eq(department)
    expect(owner.reload.owner_instance).to eq(department)
    expect(owner.entries.generic_search("Ticket").to_a).to eq([entry])
    expect(entry.debit_amounts.to_a).to eq([line])
    expect(line.book_account.balance).to eq(35)
    expect(line.book_account.debits_balance).to eq(35)
    expect(owner.book_accounts.generic_search("Cash").to_a).to eq([line.book_account])
  end

  it "stored class must match the entry and amount that were validated" do
    entry = create(:book).entries.build
    debit = entry.debit(account("cash"), 7)
    entry.credit(account("capital"), 7)
    entry.type = Accounting::Adjustment.sti_name
    expect(entry.save).to be_falsey
    expect(entry.errors[:type]).to be_present
    entry.type = nil
    debit.type = Accounting::Amounts::Credit.sti_name
    expect(entry.save).to be_falsey
    expect(debit.errors[:type]).to be_present
    debit.type = Accounting::Amounts::Debit.sti_name
    entry.save!
    expect(entry.update(type: Accounting::Adjustment.sti_name)).to be_falsey
    expect(Accounting::Entry.find(entry.id)).to be_an_instance_of(Accounting::Entry)
    expect(entry.amounts.find(debit.id)).to be_an_instance_of(Accounting::Amounts::Debit)
  end

  it "hierarchy reads keep the original owner and registered subtype" do
    root = create(:book)
    child = create(:book, name: "Child", parent: root)
    leaf = create(:book, name: "Leaf", parent: child)
    outside = create(:book, name: "Other")
    [root, child, leaf, outside].each_with_index do |owner, index|
      entry = owner.entry_receipts.build(date: Date.current)
      entry.debit(account("cash"), index + 1)
      entry.credit(account("capital"), index + 1)
      entry.save!
      owner.statements.create!(data: {difference: owner.trial_balance})
    end
    expect(root.entries.pluck(:book_id)).to eq([root.id])
    expect(root.descendant_entries.pluck(:book_id).sort).to eq([child.id, leaf.id].sort)
    expect(root.descendant_entry_receipts.pluck(:book_id).sort).to eq([child.id, leaf.id].sort)
    expect(root.subtree_entries.size).to eq(3)
    expect(root.subtree_entry_receipts.size).to eq(3)
    expect(root.descendant_statements.size).to eq(2)
    expect(root.subtree_statements.size).to eq(3)
    expect(root.subtree_book_accounts.size).to eq(6)
    expect(root.descendant_book_accounts.size).to eq(4)
    expect(leaf.descendant_entries).to be_empty
    expect(root.subtree_book_accounts.where(account: account("cash")).balances.values.sort).to eq([1, 2, 3])
    loaded = Accounting::Book.includes(:descendant_entries, :subtree_book_accounts).find(root.id)
    expect(loaded.descendant_entries.map(&:book_id).sort).to eq([child.id, leaf.id].sort)
    expect(loaded.subtree_book_accounts.size).to eq(6)
  end

  it "host account inherits the family across generated associations" do
    north = create(:book)
    south = create(:book, name: "South")
    equipment = Accounting::Equipment.create!(name: "Machine")
    [north, south].zip([80, 125]).each do |owner, value|
      entry = owner.entries.build(date: Date.current)
      entry.debit(equipment, value)
      entry.debit(account("cash"), 20)
      entry.credit(account("capital"), value + 20)
      entry.save!
    end

    assets = north.account_assets
    machines = north.public_send(Accounting::Equipment.account_relation_name_on_book)
    expect(machines.to_a).to eq([equipment])
    expect(assets.pluck(:id).sort).to eq([account("cash").id, equipment.id].sort)
    expect(equipment.books.pluck(:id).sort).to eq([north.id, south.id].sort)
    typed = Accounting::Equipment.account_relation_name_on_book_account
    position = north.book_accounts.includes(typed).find_by!(account: equipment)
    expect(position.association(typed)).to be_loaded
    expect(position.public_send(typed)).to eq(equipment)
    expect(position.balance).to eq(80)
    expect(machines.balance).to eq(80)
    expect { machines.balance(book: south) }.to raise_error(ArgumentError)
    expect(assets.balance).to eq(100)
    expect(assets.where(id: equipment.id).balance).to eq(80)
    expect(south.account_equipment.balance).to eq(125)
    expect(south.account_assets.balance).to eq(145)
    expect(north.book_accounts.generic_search("Machine").to_a).to eq([position])
  end

  it "a host can declare a side on an independent amount class" do
    expect(Accounting::Deposit).to be_debit
    expect(Accounting::Deposit).not_to be_credit
    expect(Accounting::Amount).not_to be_debit
    expect(Accounting::Amounts::Credit).to be_credit
    owner = create(:book)
    entry = owner.entries.new(date: Date.current)
    line = entry.public_send(Accounting::Deposit.amount_relation_name_on_entry)
      .build(account: account("cash"), amount: 12)
    entry.credit(account("capital"), 12)
    expect(line).to be_debit
    expect(entry.debit_amounts.to_a.first).to equal(line)
    expect(entry.amounts.to_a.first).to equal(line)
    entry.save!
    expect(entry.reload.debit_amounts.to_a).to eq([line])
    expect(line.book_account.balance).to eq(12)
    expect(Accounting::Amount.new(side: "credit").side).to eq("credit")
  end

  it "typed builders and nested updates share the complete collection" do
    owner = create(:book)
    entry = owner.entries.build
    debit = entry.amount_deposits.build(account: account("cash"), amount: 8)
    credit = entry.credit(account("revenue"), 8)
    expect(entry.amounts.to_a).to eq([debit, credit])
    entry.save!
    entry.reload.update!(amount_deposits_attributes: [{id: debit.id, amount: 11}],
                         credit_amounts_attributes: [{id: credit.id, amount: 11}])
    expect(entry.amounts.reload.pluck(:amount)).to eq([11, 11])
    reversal = entry.reverse!
    expect(reversal.credit_amounts.first).to be_an_instance_of(Accounting::Refund)
    expect(owner.amount_deposits.ids).to eq([debit.id])
    expect(owner.subtree_amount_refunds.ids).to eq([reversal.credit_amounts.first.id])
    position = debit.reload.book_account
    expect(position.balance).to eq(0)
    expect(position.amounts.total).to eq(22)
    expect(position.amounts).not_to respond_to(:balance)
  end

  it "keeps equal occurrences independent across the typed and complete collections" do
    entry = build(:entry, book: create(:book), value: 8)
    debits = entry.debit_amounts
    second = entry.amount_deposits.build(account: account("cash"), amount: 8)
    entry.credit(account("capital"), 8)
    expect(debits.size).to eq(2)
    expect(debits.total).to eq(16)
    expect(debits.last).to equal(second)
    expect(entry.amounts.size).to eq(4)
    entry.save!
    expect(entry.debit_amounts.map(&:id).uniq.size).to eq(2)
    expect(entry.reload.amounts.count).to eq(4)
  end

  it "edits the same occurrence through the complete collection, a side and a nested writer" do
    entry = create(:entry).reload
    debit = entry.debit_amounts.first
    expect(entry.amounts.find(debit.id)).to equal(debit)
    debit.metadata = {note: "original edit"}
    entry.debit_amounts_attributes = [{id: debit.id, amount: 13}]
    entry.credit_amounts.first.amount = 13
    entry.save!
    expect(entry.reload.amounts.pluck(:amount)).to eq([13, 13])
    expect(entry.debit_amounts.first.metadata.as_json.fetch("note")).to eq("original edit")
  end

  it "applies complete movement validation to a direct edit without preloading" do
    entry = create(:entry).reload
    entry.amounts.first.amount = 13
    expect(entry.save).to be(false)
    expect(entry.errors.of_kind?(:base, :unbalanced)).to be(true)
    expect(entry.reload.amounts.pluck(:amount)).to eq([10, 10])
  end

  it "keeps preloaded host amounts and their nested BookAccounts when editing" do
    entry = create(:book).entries.build
    entry.amount_deposits.build(account: account("cash"), amount: 8)
    entry.credit(account("capital"), 8)
    entry.save!

    loaded = Accounting::Entry.includes(amount_deposits: :book_account).find(entry.id)
    deposit = loaded.amount_deposits.first
    expect(deposit.association(:book_account)).to be_loaded
    expect(loaded.association(:amounts)).not_to be_loaded
    expect(loaded.debit_amounts.first).to equal(deposit)
    expect(loaded.amounts.find(deposit.id)).to equal(deposit)
    deposit.amount = 14
    loaded.credit_amounts.first.amount = 14
    loaded.save!
    expect(deposit.book_account.cached_balance).to eq(14)
  end

  it "uses the current side of a generic line even before saving" do
    entry = create(:book).entries.build
    line = entry.amounts.build(account: account("cash"), side: "debit", amount: 10)
    debits = entry.debit_amounts
    credits = entry.credit_amounts
    expect(debits.to_a).to eq([line])
    line.side = "credit"
    expect(debits).to be_empty
    expect(credits).to include(line)
    expect(credits.total).to eq(10)
  end

  it "book scope and cache callbacks" do
    owner = create(:book)
    config = Accounting.config.models
    default = config.book.default
    caching = config.book_account.balance_caching
    called = []
    config.book_account.balance_caching do |position, calculate, options|
      called << [position.id, options]
      calculate.call
    end
    standalone = Accounting::Entry.new(date: Date.current)
    standalone.debit(account("cash"), 1)
    standalone.credit(account("capital"), 1)
    expect(standalone).not_to be_valid
    expect(standalone.errors[:book]).to be_present
    expect { Accounting::Accounts::Asset.balance }.to raise_error(ArgumentError)
    config.book.default = proc { owner }
    entry = Accounting::Entry.new(date: Date.current)
    entry.debit(account("cash"), 1)
    entry.credit(account("capital"), 1)
    entry.save!
    position = owner.book_accounts.first
    expect(position.cached_balance(from: Date.current)).to eq(1)
    expect(called).to eq([[position.id, {from: Date.current, to: nil}]])
    expect(entry.book).to eq(owner)
    different = create(:book, name: "Other")
    expect(Accounting::Accounts::Asset.balance).to eq(1)
    expect(Accounting::Accounts::Asset.where(id: account("accounts_receivable").id).balance).to eq(0)
    expect(Accounting::Accounts::Asset.balance(book: different)).to eq(0)
    expect(different.account_assets.balance).to eq(0)
    expect(different.entries.build.book).to eq(different)
    expect(Accounting::Entry.new(book_id: different.id).book).to eq(different)
    Accounting.config.set_default_book { raise "An explicit Book already exists" }
    expect(different.entries.build.book).to eq(different)
    expect(Accounting::Entry.new(book: different).book).to eq(different)
    expect(owner.account_assets.balance).to eq(1)
    expect(Accounting::Accounts::Asset.balance(book: different)).to eq(0)
    Accounting.config.set_default_book(different)
    expect(Accounting::Entry.new.book).to eq(different)
    expect(Accounting::Accounts::Asset.balance).to eq(0)
    expect(owner.account_assets.balance).to eq(1)
    Accounting.config.set_default_book { owner }
    expect(Accounting::Accounts::Asset.balance).to eq(1)
  ensure
    config.book.default = default
    config.book_account.balance_caching = caching
  end

  it "publication waits for commit" do
    seen = []
    bus = Accounting::Entry.eventable_bus
    subscriber = bus.subscribe(:accounting_entry, :created) { |event| seen << event[:object].id }
    owner = create(:book)
    write = lambda do
      entry = owner.entries.new(date: Date.current)
      entry.debit(account("cash"), 7)
      entry.credit(account("capital"), 7)
      entry.save!
      entry
    end
    Accounting::Entry.transaction do
      write.call
      raise ActiveRecord::Rollback
    end
    expect(seen).to be_empty
    saved = write.call
    expect(seen).to eq([saved.id])
  ensure
    bus.instance(:accounting_entry).unsubscribe(subscriber) if subscriber
  end
end
