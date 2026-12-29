# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Accounting across Book boundaries" do
  let(:company) { create(:book, name: "Company") }
  let(:division) { create(:book, parent: company, name: "Division") }
  let(:team) { create(:book, parent: division, name: "Team") }
  let(:day) { Date.new(2026, 2, 10) }
  let(:closing) { {from: day, through: day.next_day} }

  it "combines the applicable ranges without copying policy, ownership or reporting periods" do
    team.update!(period: {from: day.prev_day, to: day}, closings: [{from: day + 4, through: day + 4}])
    company.update!(closings: [closing], period: {from: day.next_day, to: day.next_day})
    division.update!(closings: [{through: day - 2}])
    expect((-2..4).map { |offset| team.closed_on?(day + offset) }).to eq([true, false, true, true, false, false, true])
    expect(company.closed_on?(day + 4)).to be(false)
    expect(team.closings.length).to eq(1)
    expect(team.period.from).to eq(day.prev_day)
    open = create(:entry, book: team, date: day.prev_day)
    expect(open.book).to eq(team)
    expect(company.entries).to be_empty
    expect(team.account_assets.balance).to eq(10)
    expect(company.subtree_account_assets.balance).to eq(0)
    company.update!(closings: [])
    expect(team.closed_on?(day)).to be(false)
    expect(team.closed_on?(day + 4)).to be(true)
  end

  it "protects both dates, the whole movement and its evidence while allowing a new correction on an open date" do
    original = create(:entry, book: team, date: day)
    evidence = original.amounts.first.accounting_attachments.create!
    open = create(:entry, book: team, date: day - 1)
    draft = create(:entry, book: team, date: day, state: :pending)
    prepared = build(:entry, book: team, date: day)
    expect(prepared).to be_valid
    Accounting::Book.find(company.id).update!(closings: [closing])
    expect(prepared.save).to be(false)
    expect(draft.post).to be(false)
    expect(open.update(date: day)).to be(false)
    expect(original.update(date: day - 1)).to be(false)
    original.reload.amounts.each { |line| line.amount = 40 }
    expect(original.save).to be(false)
    expect(original.reload.destroy).to be(false)
    expect(evidence.reload.owner).to be_persisted
    expect { original.reload.reverse!(date: day.next_day) }.to raise_error(ActiveRecord::RecordInvalid)
    correction = original.reverse!(date: day + 2)
    expect(correction.book).to eq(team)
    expect(company.subtree_account_assets.balance(to: day)).to eq(20)
    expect(company.subtree_account_assets.balance).to eq(10)
  end

  it "checks old and new ancestors with the dates of the entire moving subtree" do
    entry = create(:entry, book: team, date: day)
    destination = create(:book, closings: [closing])
    expect(division.update(parent: destination)).to be(false)
    expect(division.errors.of_kind?(:parent, :closed_membership)).to be(true)
    company.update!(closings: [closing])
    expect(division.reload.update(parent: nil)).to be(false)
    expect(company.reload.subtree_entries).to contain_exactly(entry)
    sibling = create(:book, parent: company)
    division.reload.update!(parent: sibling)
    expect(company.reload.subtree_entries).to contain_exactly(entry)
    expect(entry.reload.book).to eq(team)
    expect(team.reload.closed_on?(day)).to be(true)
    company.update!(closings: [{through: day.prev_day}])
    division.reload.update!(parent: nil)
    expect(company.reload.subtree_entries).to be_empty
    expect(team.reload.closed_on?(day)).to be(false)
  end

  it "retains a Book before its first entry, through reassignment and after detachment" do
    book = create(:book)
    [nil, division, company, nil].each do |parent|
      book.update!(parent: parent)
      expected_paths = book.reload.self_and_ancestors.ids
      expect(book.destroy).to be(false)
      expect(book.errors.of_kind?(:base, :book_retained)).to be(true)
      expect { book.destroy! }.to raise_error(ActiveRecord::RecordNotDestroyed)
      expect(book.reload.parent).to eq(parent)
      expect(book.self_and_ancestors.ids).to eq(expected_paths)
    end
    expect(book.ancestor_ids).to be_empty
    expect(book.self_and_ancestors).to contain_exactly(book)
  end

  it "preserves a host Book through its owner, its class and direct deletion attempts" do
    owner = Department.create!(name: "Unit")
    book = owner.accounting_book_managed_books.create!(name: "Department", currency: "MYR", parent: company)
    book.update!(parent: nil)
    expect { owner.accounting_books.destroy(book) }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { owner.accounting_book_managed_books.destroy_all }.to raise_error(ActiveRecord::DeleteRestrictionError)
    Accounting::Book.destroy(book.id)
    expect(book.reload.owner).to eq(owner)
    expect(book.self_and_ancestors).to contain_exactly(book)
    # Rails delete skips callbacks. Every persisted Book has a self path with foreign keys.
    expect { book.delete }.to raise_error(ActiveRecord::InvalidForeignKey)
    expect { Accounting::Book.where(id: book.id).delete_all }.to raise_error(ActiveRecord::InvalidForeignKey)
    expect(owner.reload.accounting_books).to contain_exactly(book)
  end

  it "protects the hierarchy from removal through the parent collection" do
    child = team
    child.parent = nil
    expect(child.destroy).to be(false)
    expect(child.reload.parent).to eq(division)
    expect { division.children.destroy(child) }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { division.children.delete(child) }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { division.children.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { division.children = [] }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect(child.reload.ancestor_ids).to contain_exactly(company.id, division.id)
    expect(division.reload.children).to contain_exactly(child)
    expect(division.children.hash_tree.keys).to eq([child])
  end

  it "keeps reporting collections from changing hierarchy paths" do
    entry = create(:entry, book: team, date: day)
    company.update!(closings: [closing])
    other = create(:book)
    expect { company.subtree_books.delete(team) }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { company.subtree_books.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { company.subtree_books << other }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { company.descendant_books << other }.to raise_error(ActiveRecord::HasManyThroughNestedAssociationsAreReadonly)
    expect(team.reload.closed_on?(day)).to be(true)
    expect(company.reload.subtree_entries).to contain_exactly(entry)
    expect(other.reload.ancestor_ids).to be_empty
  end

  it "keeps an established position even after offsetting the original entry" do
    cash = Accounting::Accounts::Asset.create!(name: "Petty cash")
    entry = create(:entry, book: company, date: day, debit_account: cash)
    position = entry.debit_amounts.first.book_account
    entry.reverse!(date: day.next_day)
    expect(position.balance).to be_zero
    expect { company.destroy! }.to raise_error(ActiveRecord::RecordNotDestroyed)
    expect { position.destroy! }.to raise_error(ActiveRecord::RecordNotDestroyed)
    expect { position.account.destroy! }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect(position.reload.amounts.length).to eq(2)
  end

  it "keeps the identity of a retained selection when its book changes grouping" do
    statement = team.statements.create!(number: "A", data: {rows: [1, 2]})
    expect(statement.update(number: "B")).to be(false)
    expect(statement.reload.update(created_at: 1.day.ago)).to be(false)
    statement.reload.data["rows"].clear
    expect(statement.save).to be(false)
    team.update!(parent: company)
    expect(statement.reload.book).to eq(team)
    expect(statement.data.fetch("rows")).to eq([1, 2])
    expect(company.subtree_statements).to contain_exactly(statement)
    expect(division.reload.subtree_statements).to be_empty
  end

  it "keeps a single classification and counts every selected position exactly once" do
    [company, division, team].each_with_index { |book, i| create(:entry, book: book, value: i + 1, date: day) }
    expect(company.subtree_account_assets).to contain_exactly(account("cash"))
    expect(company.account_assets.balance).to eq(1)
    expect(company.descendant_account_assets.balance).to eq(5)
    expect(company.subtree_account_assets.generic_search("Cash", {}, "name asc").limit(1).balance).to eq(6)
    expect(company.subtree_book_accounts.trial_balance).to eq(0)
    expect(company.subtree_debit_amounts.posted.total).to eq(6)
  end

  it "keeps per-position values readable and refuses a combined figure in different units" do
    create(:entry, book: company, date: day, value: 10)
    team.update!(currency: "USD")
    create(:entry, book: team, date: day.next_day, value: 20)
    expect(company.subtree_book_accounts.balances.values).to match_array([10, 10, 20, 20])
    expect { company.subtree_account_assets.balance }.to raise_error(ArgumentError, /currency/)
    expect { company.subtree_debit_amounts.posted.total }.to raise_error(ArgumentError, /currency/)
    expect { company.subtree_book_accounts.trial_balance }.to raise_error(ArgumentError, /currency/)
    expect(company.subtree_book_accounts.trial_balance(to: day)).to be_zero
    expect(company.subtree_debit_amounts.total(to: day)).to eq(10)
    expect(company.subtree_amounts.posted.group(:side).total(to: day)).to eq("debit" => 10, "credit" => 10)
  end
end
