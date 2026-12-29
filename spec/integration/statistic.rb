# frozen_string_literal: true

# Supply the host's lib directory for this optional integration.
require "rails_helper"
require "support/trade"
$LOAD_PATH.unshift File.expand_path(ENV.fetch("STATISTIC_LIB"))
require "generators/statistic/install/templates/00_statistic"

Accounting::Amount.has_statistics do
  by_side do
    metric :grouped_sum
    group_by :side
    field :book_amount
  end
end

RSpec.describe "Host measures over a financial selection" do
  it "keeps the buyer and date selection, including equal occurrences, when removing pagination" do
    book = create(:book)
    customer = TradeCustomer.create!(name: "Buyer")
    buyer = customer.purchases.create!(number: "A")
    neighbor = TradeCustomer.create!(name: "Other").purchases.create!(number: "B")
    due = account("accounts_receivable")
    create(:trade_entry, book: book, reference: buyer, debit_account: due, value: 70, date: Date.yesterday)
    create(:trade_entry, book: book, reference: neighbor, debit_account: due, value: 90)
    2.times { create(:trade_entry, book: book, reference: buyer, debit_account: due, value: 30) }
    receipt = buyer.receipts.create!(number: "Paid")
    create(:trade_entry, book: book, reference: receipt, credit_account: due, value: 20)

    history = customer.trade_amounts(book)
    page = history.with_running_balance(normal_side: :credit, from: Date.current).limit(1).offset(1)
    result = Accounting::Amount.statistic(:by_side, records: page.unscope(:limit, :offset))
    values = result.as_json.fetch("data").to_h { |row| [row.fetch("key"), row.fetch("value").to_d] }
    expect(values).to eq("debit" => 60, "credit" => 20)
    expect(history.movement_totals(normal_side: :credit, from: Date.current)).to eq(
      opening_balance: -70, total_debit: 60, total_credit: 20, balance: -110
    )
  end
end
