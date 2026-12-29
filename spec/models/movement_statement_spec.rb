# frozen_string_literal: true

require "rails_helper"
require "support/trade"

RSpec.describe "Statements from posted movements" do
  let(:customer) { TradeCustomer.create!(name: "North") }
  let(:neighbor) { TradeCustomer.create!(name: "South") }
  let(:book) { create(:book) }
  let(:day) { Date.new(2026, 2, 5) }
  let(:due) { account("accounts_receivable") }
  let(:a) { customer.purchases.create!(number: "A") }
  let(:b) { customer.purchases.create!(number: "B") }
  let(:c) { customer.purchases.create!(number: "C") }
  let(:foreign) { neighbor.purchases.create!(number: "D") }

  def charge(order, value, date, ledger: book)
    sale = ledger.entry_trade_entries.build(reference: order, description: "Sale", date: date)
    sale.debit(due, value, composition_key: "customer")
    sale.credit(account("revenue"), value)
    sale.save!
    sale
  end

  def receive(order, value, date)
    receipt = order.receipts.create!(number: "Payment")
    entry = book.entry_trade_entries.build(reference: receipt, description: "Received", date: date)
    entry.debit(account("cash"), value)
    entry.credit(due, value, composition_key: "customer")
    entry.save!
    entry
  end

  before do
    charge(a, 100, day - 3)
    charge(b, 60, day - 2)
    charge(c, 40, day - 1)
    receive(a, 30, day)
    charge(foreign, 90, day)
    charge(a, 50, day, ledger: create(:book))
    book.entries.create!(reference: a, date: day, state: :pending)
  end

  it "reads a page in journal order and independent period figures without constructing the document" do
    history = customer.trade_amounts(book)
    bounds = {from: day - 2, to: day}
    rows = history.with_running_balance(normal_side: :credit, **bounds)
    expect(rows).to be_a(ActiveRecord::Relation)
    expect(rows).not_to be_loaded
    expect(history.movement_totals(normal_side: :credit, **bounds)).to eq(
      opening_balance: -100, total_debit: 100, total_credit: 30, balance: -170
    )
    expect(rows).not_to be_loaded
    expect(rows.offset(2).limit(2).map(&:running_balance)).to eq([-170])
    expect(rows.where(side: "credit").first.running_balance).to eq(-170)
    expect(rows.limit(2).map(&:running_balance)).to eq([-160, -200])
    expect(history.movement_totals(normal_side: :credit, from: day.next_day, to: day + 3)).to eq(
      opening_balance: -170, total_debit: 0, total_credit: 0, balance: -170
    )
    document = customer.accounting_statement_customer_histories.build(book: book).prepare(**bounds)
    expect(document.rows.pluck("balance").map(&:to_d)).to eq(rows.map(&:running_balance))
    document.save!
  end

  it "follows each applied receipt through reversal without changing the previously retained bill" do
    applied = receive(a, 40, day)
    receive(b, 60, day)
    receive(c, 20, day)
    selected = {purchase_ids: [a.id, b.id]}
    bills = customer.accounting_statement_selected_purchases
    saved = bills.build(book: book).prepare(**selected)
    saved.save!
    expect(saved.balance).to eq(30)
    history = customer.trade_amounts(book)
    expect(history.net_movement(normal_side: :credit)).to eq(-50)
    cause = customer.purchases.create!(number: "Correction")
    correction = applied.reverse!(date: day.next_day, reference: cause)
    expect(correction.reference).to eq(cause)
    expect(bills.build(book: book).prepare(purchase_ids: [cause.id])).not_to be_valid
    current = customer.trade_amounts(book, **selected)
    expect(current.net_movement(normal_side: :debit)).to eq(70)
    expect(current.with_running_balance(normal_side: :debit).last.running_balance).to eq(70)
    expect(bills.build(book: book).prepare(**selected).balance).to eq(70)
    expect(history.net_movement(normal_side: :credit)).to eq(-90)
    expect(saved.reload.balance).to eq(30)
    expect(book.trial_balance).to be_zero
  end

  it "keeps posted applications with their buyer after transfer and a correction without a new source" do
    applied = receive(a, 10, day)
    a.update!(buyer: neighbor)
    expect(customer.trade_amounts(book).net_movement(normal_side: :debit)).to eq(160)
    expect(neighbor.trade_amounts(book).net_movement(normal_side: :debit)).to eq(90)
    expect(applied.reverse!.reference).to be_nil
    expect(customer.trade_amounts(book).net_movement(normal_side: :debit)).to eq(170)
    expect(neighbor.trade_amounts(book).net_movement(normal_side: :debit)).to eq(90)
  end

  it "presents two selections with independent signs, retains both and leaves the journal alone" do
    history = customer.accounting_statement_customer_histories.build(book: book, number: "History")
    bill = customer.accounting_statement_selected_purchases.build(book: book, number: "Bill")
    expect do
      history.prepare(from: day - 2, to: day)
      bill.prepare(purchase_ids: [a.id, b.id], from: nil, to: day)
    end.not_to change(Accounting::Statement, :count)
    expect(history.opening_balance).to eq(-100)
    expect(history.total_debit).to eq(100)
    expect(history.total_credit).to eq(30)
    expect(history.balance).to eq(-170)
    expect(history.rows.map { |row| row["balance"].to_d }).to eq([-160, -200, -170])
    expect(bill.balance).to eq(130)
    expect(bill.rows.map { |row| row.dig("details", "purchase_id") }).to eq([a.id, b.id, a.id])
    expect(bill.rows.map { |row| row.dig("details", "reference") }).to eq(%w[A B Payment])
    expect(book.book_accounts.find_by!(account: due).balance).to eq(260)
    expect { history.save!; bill.save! }.not_to change(Accounting::Entry, :count)
    expect(customer.accounting_statements).to contain_exactly(history, bill)
    expect(book.trial_balance).to be_zero

    a.update!(number: "New label")
    receive(a, 10, day.next_day)
    expect(bill.reload.balance).to eq(130)
    expect(bill.rows.first.dig("details", "reference")).to eq("A")
    expect { bill.prepare }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect(customer.accounting_statement_selected_purchases.build(book: book)
      .prepare(purchase_ids: [a.id, b.id]).balance).to eq(120)
  end

  it "retains the selected purchases even when all of their movements precede the period" do
    bill = customer.accounting_statement_selected_purchases.build(book: book)
    bill.prepare(purchase_ids: [a.id, b.id, a.id], from: day.next_day, to: day + 3)
    expect(bill.rows).to be_empty
    expect(bill.balance).to eq(130)
    bill.save!
    expect(bill.reload.purchase_ids).to match_array([a.id.to_s, b.id.to_s])
    bill.data["selection"]["purchase_ids"].clear
    expect(bill.save).to be(false)
  end

  it "rejects a mixed customer selection and a preview reassigned before retention" do
    bill = customer.accounting_statement_selected_purchases.build(book: book)
    expect(bill.prepare(purchase_ids: [])).not_to be_valid
    expect(bill.errors[:purchase_ids]).to be_present
    expect(bill.prepare(purchase_ids: [a.id, foreign.id])).not_to be_valid
    expect(bill.rows.pluck("details").pluck("purchase_id").uniq).to eq([a.id])
    another_book = customer.purchases.create!(number: "Elsewhere")
    charge(another_book, 10, day, ledger: create(:book))
    expect(bill.prepare(purchase_ids: [another_book.id])).not_to be_valid
    bill.prepare(purchase_ids: [a.id])
    bill.consumer = neighbor
    expect(bill.save).to be(false)
    bill.consumer = customer
    bill.book = create(:book)
    expect(bill.save).to be(false)
  end

  it "retains the party at preparation and rejects a substituted financial representation" do
    document = customer.accounting_statement_customer_histories.build(book: book).prepare
    expect(document.dup).not_to be_valid
    name = customer.name
    customer.update!(name: "Renamed")
    document.data["balance"] = "99"
    expect(document.save).to be(false)
    expect(document.errors[:data]).to be_present
    document.prepare
    document.consumer_metadata[:name] = "Replaced"
    expect(document.save).to be(false)
    expect(document.errors[:consumer]).to be_present
    document.prepare
    customer.update!(name: name)
    receive(a, 10, day.next_day)
    document.save!
    expect(document.reload.balance).to eq(-170)
    expect(customer.trade_amounts(book).net_movement(normal_side: :credit)).to eq(-160)
    expect(document.reload.consumer_metadata.fetch("name")).to eq("Renamed")

    copy = document.dup
    expect(copy.save).to be(false)
  end

  it "can select across positions without adding the other side of every movement" do
    transfer = book.entry_trade_entries.build(reference: a, description: "Advance", date: day)
    transfer.debit(account("cash"), 10)
    transfer.credit(account("accounts_payable"), 10, composition_key: "customer")
    transfer.save!
    history = customer.accounting_statement_customer_histories.build(book: book).prepare
    expect(history.balance).to eq(-160)
    expect(history.rows.pluck("book_account_id").uniq.size).to eq(2)
    expect(book.book_accounts.find_by!(account: due).balance).to eq(260)
    expect(book.trial_balance).to be_zero
  end

  it "distinguishes equal movements and counts one occurrence once across joins" do
    movement = charge(a, 100, day)
    line = movement.amounts.find_by!(composition_key: "customer")
    2.times { line.accounting_attachments.create! }
    selection = book.amounts.where(composition_key: "customer").left_joins(:accounting_attachments)
    expect(selection.net_movement(normal_side: "debit")).to eq(360)
    expect(selection.movement_totals(normal_side: "debit")).to include(total_debit: 390, total_credit: 30, balance: 360)
    expect { selection.limit(1).with_running_balance(normal_side: "credit") }.to raise_error(ArgumentError, /pagination/)
    expect(selection.each_with_balance(normal_side: "debit").map { |item, _| item.id }.count(line.id)).to eq(1)
    expect(selection.each_with_balance(normal_side: "credit").map { |_, balance| balance }.last).to eq(-360)
  end

  it "applies an existing credit to an order without counting the release as another charge" do
    advance = book.entry_trade_entries.build(date: day, description: "Advance",
      application: {"buyer_id" => customer.id, "purchase_id" => nil, "number" => "Advance"})
    advance.debit(account("cash"), 20)
    advance.credit(account("accounts_payable"), 20)
    advance.save!
    credit = book.entry_trade_entries.build(reference: a, date: day, description: "Credit applied")
    credit.debit(account("accounts_payable"), 20)
    credit.credit(due, 20)
    credit.save!
    expect(customer.trade_amounts(book).net_movement(normal_side: :credit)).to eq(-150)
    bill = customer.accounting_statement_selected_purchases.build(book: book)
    expect(bill.prepare(purchase_ids: [a.id], to: day).balance).to eq(50)
    bill.save!
    credit.reverse!(date: day.next_day)
    expect(customer.trade_amounts(book).net_movement(normal_side: :credit)).to eq(-150)
    expect(customer.trade_amounts(book, purchase_ids: [a.id]).net_movement(normal_side: :debit)).to eq(70)
    expect(bill.reload.balance).to eq(50)
  end

  it "excludes a purchase charged only after the requested cutoff" do
    bill = customer.accounting_statement_selected_purchases.build(book: book)
    expect(bill.prepare(purchase_ids: [a.id, c.id], to: day - 2)).not_to be_valid
    expect(bill.errors[:purchase_ids]).to be_present
  end

  it "carries the prior result across an empty period and renders the retained rows" do
    history = customer.accounting_statement_customer_histories.build(book: book)
    history.prepare(from: day.next_day, to: day + 3)
    expect(history.rows).to be_empty
    expect(history.balance).to eq(-170)
    expect(history.opening_balance).to eq(history.balance)
    expect { history.prepare(from: day, to: day - 1) }.to raise_error(ArgumentError)
    history.prepare(from: day, to: day).save!
    Accounting.config.api.authenticate = proc { :reader }
    Accounting.config.api.authorize = proc { current_user == :reader }
    path = "/consumers/trade_customers/#{customer.id}/statements/#{history.id}"
    response = Rack::MockRequest.new(Accounting::Engine).get(path)
    expect(response.status).to eq(200)
    expect(response.body).to include("Payment", "Received", "-170.0")
  end
end
