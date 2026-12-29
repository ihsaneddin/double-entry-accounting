# frozen_string_literal: true

require "rails_helper"
require "support/trade"
require "pagy"

# This host exposes a buyer's own live history. The Book is admitted by host policy.
class AccountingHost::HistoryController < Accounting::ApplicationController
  default_query_scope do |query|
    book = Accounting::Book.find(params[:book_id])
    current_user.trade_amounts(book).with_running_balance(normal_side: :credit).merge(query)
  end

  fetch_resource_and_collection! do
    model_klass "Accounting::Amount"
    resource_var_name :amount
  end
end

class AccountingHost::HistoryApi < Accounting::Grape::Base
  default_query_scope do |query|
    book = Accounting::Book.find(params[:book_id])
    current_user.trade_amounts(book).with_running_balance(normal_side: :credit).merge(query)
  end

  fetch_resource_and_collection! do
    model_klass "Accounting::Amount"
  end

  resources :history do
    params do
      requires :book_id
      optional :page, type: Integer
      optional :per_page, type: Integer
      optional :search, type: String
    end
    get "", authorize: [:read, Accounting::Amount], model_name: proc { model_klass },
            action: "index", action_name: "index" do
      presenter records, locals: presenter_local_options
    end
  end
end

RSpec.describe "A customer reading live accounting history" do
  it "applies the host population before running balances and search and pagination afterwards" do
    buyer = TradeCustomer.create!(name: "Buyer")
    other = TradeCustomer.create!(name: "Other")
    book = create(:book)
    order = buyer.purchases.create!(number: "A")
    receipt = order.receipts.create!(number: "P")
    due = account("accounts_receivable")
    create(:trade_entry, book: book, reference: order, debit_account: due, value: 100, date: Date.yesterday)
    create(:trade_entry, book: book, reference: other.purchases.create!(number: "B"), debit_account: due, value: 90)
    create(:trade_entry, book: book, reference: receipt, credit_account: due, value: 30, date: Date.current)
    [[AccountingHost::HistoryController.action(:index), Accounting.config.api, "/history"],
     [AccountingHost::HistoryApi, Accounting.config.grape_api, "/history"]].each do |app, config, path|
      config.authenticate = proc { buyer }
      config.authorize = proc { current_user == buyer && params[:book_id].to_s == book.id.to_s }
      reader = Rack::MockRequest.new(app)
      denied = reader.get("#{path}?book_id=#{create(:book).id}", "HTTP_ACCEPT" => "application/json")
      expect(denied.status).to eq(404)
      url = "#{path}?book_id=#{book.id}"
      page = reader.get("#{url}&page=2&per_page=1", "HTTP_ACCEPT" => "application/json")
      expect(page.status).to eq(200), page.body.first(160)
      expect(page["Total"].to_i).to eq(2)
      expect(JSON.parse(page.body)).to contain_exactly(include("side" => "credit", "running_balance" => "-70.0"))
      credit = reader.get("#{url}&search=credit", "HTTP_ACCEPT" => "application/json")
      expect(JSON.parse(credit.body)).to eq(JSON.parse(page.body))
    end
    expect(Accounting::Statement.count).to be_zero
  end
end
