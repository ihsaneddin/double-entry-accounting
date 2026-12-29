# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Entry amounts" do
  before do
    @north = create(:book)
    @cash = account("cash")
    @revenue = account("revenue")
    @day = Date.new(2026, 1, 20)
  end

  def receipt(book = @north, day = @day)
    entry = book.entries.build(date: day)
    entry.debit(@cash, 40)
    entry.debit(@cash, 40)
    entry.credit(@revenue, 80)
    entry
  end

  it "validates the proposed amounts while the account still shows the recorded movement" do
    entry = @north.entries.build(date: @day)
    cash = entry.debit(@cash, 80)
    receivable = entry.debit(account("accounts_receivable"), 20)
    entry.credit(@revenue, 100)
    expect(entry.debit_amounts.total).to eq(100)
    expect(entry.credit_amounts.total).to eq(100)
    entry.save!

    entry.reload
    entry.debit_amounts_attributes = [{id: receivable.id, _destroy: true}]
    expect(entry.debit_amounts.total).to eq(80)
    expect(entry.credit_amounts.total).to eq(100)
    expect(entry.save).to be(false)
    entry.debit_amounts.find(cash.id).amount = 100
    expect(entry.debit_amounts.total).to eq(100)
    expect(cash.book_account.balance).to eq(80)
    entry.save!
    expect(cash.book_account.balance).to eq(100)
    expect(entry.reload.amounts.group(:side).total).to eq("debit" => 100, "credit" => 100)

    entry.amounts.each(&:mark_for_destruction)
    expect(entry.save).to be(false)
    expect(entry.errors[:debit_amounts]).to be_present
    expect(entry.errors[:credit_amounts]).to be_present
  end

  it "distinct lines shared across books" do
    entry = receipt
    expect(entry).to be_valid, entry.errors.full_messages.inspect
    expect(@north.book_accounts).to be_empty
    entry.save!
    expect(entry.reload.amounts.count).to eq(3)
    expect(entry.debit_amounts.count).to eq(2)
    expect(@north.book_accounts.count).to eq(2)
    expect(entry.debit_amounts.distinct.count(:book_account_id)).to eq(1)
    expect(@north.accounts.order(:id).to_a).to eq([@cash, @revenue].sort_by(&:id))
    south = create(:book, name: "South")
    receipt(south).save!
    position = @north.book_accounts.find_by!(account: @cash)
    expect(position.balance).to eq(80)
    expect(position.cached_balance).to eq(80)
    entry.reverse!(date: @day.next_day)
    expect(position.cached_balance).to eq(0)
    expect(position.cached_balance(to: @day)).to eq(80)
    expect(position.cached_balance(from: @day.next_day)).to eq(-80)
    expect(south.book_accounts.find_by!(account: @cash).balance).to eq(80)
    expect(position.debits_balance).to eq(80)
    expect(position.credits_balance).to eq(80)
  end

  it "one entry can exchange two currencies in the books unit" do
    entry = @north.entries.build(date: @day, currency: "USD")
    entry.debit(@cash, 10, book_amount: 45)
    entry.credit(account("accounts_receivable"), 45, currency: "MYR")
    entry.save!
    entry.reload
    debit = entry.debit_amounts.first
    expect(debit.currency).to eq("USD")
    expect(entry.book_currency).to eq("MYR")
    expect(debit.amount).to eq(10)
    expect(debit.book_amount).to eq(45)
    expect(debit.book_account.cached_balance).to eq(45)
    expect(debit.book_account.debits_balance).to eq(45)
    expect(debit.book_account.each_amount_with_balance.first.last).to eq(45)
    expect(@north.trial_balance).to eq(0)
    reversal = entry.reverse!(date: @day.next_day)
    credit = reversal.credit_amounts.first
    expect(credit.currency).to eq("USD")
    expect(credit.amount).to eq(10)
    expect(credit.book_amount).to eq(45)
    expect(debit.book_account.cached_balance).to eq(0)
  end

  it "correcting a rejected movement revalues its native amounts" do
    entry = @north.entries.build(date: @day)
    debit = entry.debit(@cash, 10)
    entry.credit(@revenue, 25)
    expect(entry.save).to be_falsey
    debit.amount = 25
    entry.save!
    expect(debit.reload.book_amount).to eq(25)
    expect(@north.account_assets.balance).to eq(25)
  end

  it "requires fresh valuation even after validation and typed preloading, including a repeated rounded value" do
    entry = @north.entries.build
    entry.amount_deposits.build(account: @cash, amount: 8)
    entry.credit(@revenue, 8)
    expect(entry).to be_valid
    entry.amounts.each { |line| line.assign_attributes(currency: "USD", amount: 2) }
    expect(entry.save).to be(false)
    entry.amounts.each { |line| line.book_amount = 8 }
    entry.save!

    movement = Accounting::Entry.includes(amount_deposits: :book_account).find(entry.id)
    deposit = movement.amount_deposits.first
    expect(movement.amounts.to_a.find { |line| line.id == deposit.id }).to equal(deposit)
    movement.amounts.each { |line| line.amount = "2.001" }
    expect(movement.save).to be(false)
    expect(deposit.book_account.cached_balance).to eq(8)
    movement.amounts.each { |line| line.book_amount = 8 }
    movement.save!
    expect(movement.reload.amounts.map(&:book_amount)).to eq([8, 8])
    movement.amounts.each { |line| line.assign_attributes(currency: "MYR", amount: 15) }
    movement.save!
    expect(deposit.book_account.cached_balance).to eq(15)
  end

  it "equal numbers in different units do not establish balance" do
    entry = @north.entries.build(date: @day, currency: "USD")
    debit = entry.debit(@cash, 10)
    credit = entry.credit(@revenue, 10, currency: "MYR")
    expect(entry.save).to be_falsey
    debit.book_amount = 45
    expect(entry.save).to be_falsey
    credit.book_amount = 45
    expect(entry.save).to be_falsey
    expect(@north.entries.reload).to be_empty
  end

  it "failed entry creates no participation" do
    entry = receipt
    entry.debit(@cash, 1)
    expect(entry.save).to be_falsey
    expect(@north.book_accounts).to be_empty
    expect(@north.entries.reload).to be_empty
    entry.credit(@revenue, 1)
    entry.save!
    expect(entry.amounts.count).to eq(5)
  end

  it "nested amounts and closing" do
    entry = @north.entries.create!(date: @day, amounts_attributes: [
      {account_id: @cash.id, amount: "13.375", side: :debit},
      {account_id: @revenue.id, amount: "13.375", side: :credit}
    ])
    expect(entry.amounts.first.book_account.balance).to eq(BigDecimal("13.375"))
    @north.update!(closings: [{from: @day, through: @day}])
    expect(entry.update(date: @day.next_day)).to be_falsey
    expect(entry.reload.destroy).to be_falsey
    expect(receipt.save).to be_falsey
    receipt(@north, @day.next_day).save!
  end

  it "direct line cannot unbalance a recorded movement" do
    entry = receipt
    entry.save!
    line = entry.reload.debit_amounts.first
    expect(line.update(amount: 900)).to be_falsey
    expect(line.reload.destroy).to be_falsey
    expect(entry.amounts.count).to eq(3)
    expect(line.reload.amount).to eq(40)
  end
end
