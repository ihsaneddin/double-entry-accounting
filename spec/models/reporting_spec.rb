# frozen_string_literal: true

require "rails_helper"

RSpec.describe "BookAccount balances" do
  before do
    @north = create(:book)
    @child = create(:book, name: "Child", parent: @north)
    @cash = account("cash")
    @day = Date.new(2026, 5, 5)
  end

  def receipt(owner, day, value)
    entry = owner.entries.build(date: day, description: "Receipt")
    entry.debit(@cash, value)
    entry.credit(account("revenue"), value)
    entry.save!
    entry
  end

  it "counts distinct amounts even when equal values or attachment joins repeat" do
    receipt(@child, @day, 10)
    entry = @child.entries.build(date: @day)
    first = entry.debit(@cash, 25)
    entry.debit(@cash, 25)
    entry.credit(account("capital"), 50)
    entry.save!
    2.times { first.accounting_attachments.create! }

    position = @child.book_accounts.find_by!(account: @cash)
    [@child.amounts, position.amounts, @north.subtree_amounts, @north.descendant_amounts].each do |amounts|
      cash = amounts.generic_search("Cash")
      expect(cash.total).to eq(60)
      expect(cash.group(:side).total).to eq("debit" => 60)
      expect(cash.joins(:accounting_attachments).total).to eq(25)
      by_day = cash.joins(:entry).group("accounting_entries.date")
      expect(by_day.total).to eq(@day => 60)
      expect(by_day.joins(:accounting_attachments).total).to eq(@day => 25)
      expect(cash.group(:side).having("sum(book_amount) > 50").total).to eq("debit" => 60)
      expect(cash.group(:side).having("sum(book_amount) > 60").total).to be_empty
      largest = cash.generic_search("", {}, "amount desc").limit(1)
      expect(largest.total).to eq(25)
      expect(largest.group(:side).total).to eq("debit" => 25)
    end

    entry.amounts.second.accounting_attachments.create!
    selected = position.amounts.joins(:accounting_attachments).generic_search("Cash", {}, "id asc").limit(2)
    expect(selected.map(&:amount)).to eq([25, 25])
    expect(selected.total).to eq(50)

    positions = @north.subtree_book_accounts.generic_search("Cash", {}, "account_name asc")
    expect(positions.balances).to eq(position => 60)
    expect(positions.trial_balance).to eq(60)
    ordered = @north.subtree_book_accounts.generic_search("", {}, "account_name asc")
    expect(ordered.limit(1).trial_balance).to eq(-50) # Capital
    expect(ordered.offset(1).limit(1).trial_balance).to eq(60) # Cash
    expect(@child.account_assets.generic_search("Cash", {}, "name asc").balance).to eq(60)
    expect(@north.subtree_book_accounts.trial_balance).to be_zero
  end

  it "invalidates the recorded position when a discarded edit and a removal occur together" do
    first = receipt(@north, @day, 10)
    position = first.debit_amounts.first.book_account
    expect(position.cached_balance).to eq(10)
    first.debit_amounts.first.account = nil
    first.destroy!
    expect(position.balance).to be_zero
    expect(position.cached_balance).to be_zero

    second = receipt(@north, @day, 18)
    expect(position.cached_balance).to eq(18)
    line = second.debit_amounts.first
    line.account = account("expense")
    line.mark_for_destruction
    second.debit(account("accounts_receivable"), 18)
    second.save!
    expect(position.cached_balance).to be_zero
    expect(@north.account_assets.balance).to eq(18)
    expect(@north.trial_balance).to be_zero
  end

  it "collects a receivable without recognizing the sale twice or rewriting its statement" do
    receivable = account("accounts_receivable")
    sale = @child.entry_vouchers.build(date: @day)
    cash = sale.debit(@cash, 80)
    due = sale.debit(receivable, 20)
    sale.credit(account("revenue"), 100)
    sale.save!
    expect(@north.subtree_book_accounts.balances.values).to all(be_zero)
    sale.approve!
    statement = @child.statements.create!(data: {due: due.book_account.cached_balance.to_s("F")})
    collection = @child.entries.build(date: @day.next_day)
    collection.debit(@cash, 20)
    collection.credit(receivable, 20)
    collection.save!
    expect(cash.book_account.cached_balance).to eq(100)
    expect(due.book_account.cached_balance).to be_zero
    expect(due.book_account.each_amount_with_balance.map { |_, value| value }).to eq([20, 0])
    expect(@child.account_revenues.balance).to eq(100)
    expect(@child.account_assets.balance).to eq(100)
    expect(@north.subtree_book_accounts.trial_balance).to be_zero
    expect(statement.reload.data).to eq("due" => "20.0")
    collection.reverse!(date: @day.next_day)
    expect(cash.book_account.cached_balance).to eq(80)
    expect(due.book_account.cached_balance).to eq(20)
    expect(@child.account_revenues.balance).to eq(100)
    opposite = sale.build_reversal(date: @day.next_day)
    opposite.save!
    expect(opposite).to be_draft
    expect(@child.account_revenues.balance).to eq(100)
    opposite.approve!
    expect(@north.subtree_book_accounts.balances.values).to all(be_zero)
  end

  it "contra asset reduces the family total and preserves its own credit balance" do
    equipment = Accounting::Equipment.create!(name: "Equipment")
    accumulated = Accounting::Accounts::Asset.create!(name: "Accumulated depreciation", contra: true)
    purchase = @north.entries.build(date: @day.prev_day)
    purchase.debit(equipment, 100)
    purchase.credit(account("capital"), 100)
    purchase.save!
    [@north, @child].each do |owner|
      entry = owner.entries.build(date: @day)
      entry.debit(account("expense"), 20)
      entry.credit(accumulated, 20)
      entry.save!
    end
    position = @north.book_accounts.find_by!(account: accumulated)
    expect(position.balance).to eq(20)
    expect(position.cached_balance(from: @day)).to eq(20)
    expect(position.credits_balance).to eq(20)
    expect(position.debits_balance).to eq(0)
    expect(@north.account_assets.balance).to eq(80)
    expect(@child.account_assets.balance).to eq(-20)
    expect(@north.account_assets.balance(to: @day.prev_day)).to eq(100)
    expect(@north.account_expenses.balance).to eq(20)
    expect(@north.account_equities.balance).to eq(100)
    expect(@north.account_equipment.balance).to eq(100)
    expect(@north.trial_balance(from: @day)).to eq(0)
    expect(@north.book_accounts.where(account: accumulated).trial_balance).to eq(-20)
    expect(accumulated.update(contra: false)).to be_falsey
    expect(equipment.update(type: Accounting::Accounts::Liability.sti_name)).to be_falsey
    expect { @north.accounts.balance }.to raise_error(ArgumentError)
    expect { Accounting::Account.balance(book: @north) }.to raise_error(ArgumentError)
  end

  it "contra revenue reversal in the accounts direction" do
    returns = Accounting::Accounts::Revenue.create!(name: "Sales returns", contra: true)
    receipt(@north, @day.prev_day, 100)
    entry = @north.entries.build(date: @day)
    entry.debit(returns, 15)
    entry.credit(@cash, 15)
    entry.save!
    position = @north.book_accounts.find_by!(account: returns)
    expect(position.cached_balance).to eq(15)
    expect(@north.account_revenues.balance).to eq(85)
    expect(@north.account_assets.balance).to eq(85)
    entry.reverse!(date: @day.next_day)
    expect(position.balance_before(@day.next_day)).to eq(15)
    line, running = position.each_amount_with_balance(from: @day.next_day).first
    expect(line.side).to eq("credit")
    expect(running).to eq(0)
    expect(position.balance).to eq(0)
    expect(position.cached_balance).to eq(0)
    expect(position.cached_balance(to: @day)).to eq(15)
    expect(@north.account_revenues.balance).to eq(100)
  end

  it "one book can balance all five families with both kinds of contra" do
    discount = Accounting::Accounts::Revenue.create!(name: "Discounts", contra: true)
    allowance = Accounting::Accounts::Asset.create!(name: "Allowance", contra: true)
    entry = @north.entries.build(date: @day)
    entry.debit(account("accounts_receivable"), 150)
    entry.debit(account("expense"), 10)
    entry.debit(discount, 5)
    entry.credit(allowance, 10)
    entry.credit(account("capital"), 30)
    entry.credit(account("accounts_payable"), 25)
    entry.credit(account("revenue"), 100)
    entry.save!
    receipt(@child, @day, 70)
    expect(@north.account_assets.balance).to eq(140)
    expect(@north.account_expenses.balance).to eq(10)
    expect(@north.account_equities.balance).to eq(30)
    expect(@north.account_liabilities.balance).to eq(25)
    expect(@north.trial_balance).to eq(0)
    expect(@north.account_revenues.balance).to eq(95)
    expect(@child.account_revenues.balance).to eq(70)
    expect(@north.subtree_book_accounts.trial_balance).to eq(0)
    statement = @north.statements.create!(data: {net_revenue: @north.account_revenues.balance})
    entry.reverse!(date: @day.next_day)
    expect(@north.account_revenues.balance).to eq(0)
    expect(BigDecimal(statement.reload.data["net_revenue"].to_s)).to eq(95)
  end

  it "trial balance is a signed number for the selected positions" do
    expect(@north.trial_balance).to be_zero
    receipt(@north, @day, BigDecimal("12.25"))
    debit = @north.book_accounts.where(account: @cash).trial_balance
    credit = @north.book_accounts.where(account: account("revenue")).trial_balance
    expect(debit).to eq(BigDecimal("12.25"))
    expect(credit).to eq(BigDecimal("-12.25"))
    expect(@north.trial_balance).to eq(debit + credit)
    expect(@north.trial_balance).to be_zero
  end

  it "an overdrawn asset closes on the credit side" do
    entry = @north.entries.build(date: @day)
    entry.debit(account("expense"), 23)
    entry.credit(@cash, 23)
    entry.save!
    expect(@north.account_assets.balance).to eq(-23)
    expect(@north.trial_balance).to eq(0)
    expect(@north.book_accounts.where(account: @cash).trial_balance).to eq(-23)
  end

  it "retention never reaches into another book" do
    original = receipt(@north, @day, 13)
    other = receipt(@child, @day, 200)
    receipt(@north, @day.next_day, 90)
    selection = @north.entries.where(id: [original.id, other.id])
    data = selection.as_json(only: [:id, :description], include: {amounts: {only: [:amount]}})
    statement = @north.statements.create!(number: "S1", data: {entries: data})
    original.update!(description: "Changed")
    rows = statement.reload.data.fetch("entries")
    expect(rows.pluck("id")).to eq([original.id])
    expect(rows.first.fetch("description")).to eq("Receipt")
    expect(rows.first.fetch("amounts").pluck("amount")).to eq(["13.0", "13.0"])
    expect(statement.update(data: {entries: []})).to be_falsey
    expect(@north.entries.count).to eq(2)
    expect(@north.book_accounts.find_by!(account: @cash).balance).to eq(103)
  end

  it "resolves a position's default before caching and applies the selecting Book's dates to the whole report" do
    cash = Accounting::CurrentPosition.create!(book: @child, account: @cash)
    receipt(@child, Date.yesterday, 20)
    receipt(@child, Date.current, 5)
    expect(cash.balance).to eq(5)
    expect(cash.cached_balance).to eq(5)
    expect(cash.cached_balance(from: nil)).to eq(25)
    expect(cash.cached_balance).to eq(5)

    @north.update!(period: {from: Date.yesterday, to: Date.yesterday})
    expect(@north.subtree_book_accounts.balances.fetch(cash)).to eq(20)
    expect(@north.subtree_book_accounts.trial_balance).to be_zero
    expect(@child.account_assets.balance).to eq(25)
  end

  it "uses the same requested period for cached balances and journal lines across a Book period change" do
    entry = create(:entry, book: @north, date: @day, debit_account: @cash, value: 40)
    position = entry.debit_amounts.first.book_account
    expect(position.cached_balance).to eq(40)
    current = Accounting::Book.find(@north.id)
    current.update!(period: {from: @day.next_day, to: @day.next_day})
    bounds = {from: current.period.from, to: current.period.to}
    expect(position.cached_balance(**bounds)).to eq(0)
    expect(position.amounts_with_balance(**bounds)).to be_empty
    expect(position.reload.period_balance).to eq(0)
  end

  it "stored book period is the default for each balance reader" do
    receipt(@north, @day.prev_day, 21)
    receipt(@north, @day, 13)
    receipt(@north, @day.next_day, 81)
    @north.update!(period: {from: @day, to: @day})
    @north.reload
    position = @north.book_accounts.find_by!(account: @cash)
    expect(@north.period.from).to eq(@day)
    expect(position.balance).to eq(13)
    expect(position.cached_balance).to eq(13)
    expect(position.debits_balance).to eq(13)
    expect(@north.account_assets.balance).to eq(13)
    expect(Accounting::Accounts::Asset.balance(book: @north)).to eq(13)
    expect(@north.book_accounts.where(account: @cash).trial_balance).to eq(13)
    expect(position.balance(from: nil)).to eq(34)
    expect(position.cached_balance(from: nil, to: nil)).to eq(115)
    expect(position.each_amount_with_balance.first.last).to eq(34)
    expect(@north.closed_on?(@day)).to be_falsey
    expect(@north.update(period: {from: @day.next_day, to: @day})).to be_falsey
  end

  it "running balances and trial balance" do
    receipt(@north, @day.prev_day, 21)
    receipt(@north, @day, 13)
    receipt(@child, @day, 40)
    receipt(@north, @day.next_day, 81)
    position = @north.book_accounts.find_by!(account: @cash)
    expect(position.balance_before(@day)).to eq(21)
    expect(position.each_amount_with_balance(from: @day, to: @day).first.last).to eq(34)
    expect(position.amounts.posted.during(from: @day, to: @day).size).to eq(1)
    expect(@north.book_accounts.balances.size).to eq(2)
    expect(@north.subtree_book_accounts.trial_balance(from: @day, to: @day)).to eq(0)
    balances = @north.subtree_book_accounts.where(account: @cash)
    expect(balances.trial_balance(from: @day, to: @day)).to eq(53)
    expect(balances.trial_balance(to: @day)).to eq(74)
    expect(@child.entries.count).to eq(1)
    other = create(:book, name: "Elsewhere", parent: @north, currency: "USD")
    receipt(other, @day, 5)
    expect { @north.subtree_book_accounts.trial_balance }.to raise_error(ArgumentError)
    expect { @north.subtree_amounts.each_with_balance(normal_side: :debit).to_a }.to raise_error(ArgumentError)
  end
end
