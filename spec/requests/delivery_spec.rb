# frozen_string_literal: true

require "rails_helper"

require "accounting/grape"
require "pagy"

RSpec.describe "Accounting resource delivery" do
  before do
    @north = create(:book, name: "North")
    @south = create(:book, name: "South")
    @entries = [@north, @south].map do |owner|
      entry = create(:entry, book: owner, value: 15, description: "#{owner.name} receipt")
      owner.statements.create!(number: "Sample", data: {difference: owner.trial_balance})
      entry
    end
  end

  class AccountingHost::DebitSerializer
    include ::Alba::Resource

    attribute(:chosen) { |line| [params[:resource_context], params[:current_user].to_s, line.account.name] }
  end

  class AccountingHost::DebitPresenter < Accounting::Grape::Presenters::Base
    expose(:chosen) { |line| [locals[:resource_context], current_user.to_s, line.account.name] }
  end

  class Accounting::HostDebit < Accounting::Amount
    debit

    api_resource "accounting" do
      presenter "AccountingHost::DebitSerializer"
    end

    grape_api_resource "accounting" do
      presenter "AccountingHost::DebitPresenter"
    end
  end

  it "uses each nested amount's own presenter and passes the reader context to it" do
    entry = @north.entries.build
    entry.amount_host_debits.build(account: account("cash"), amount: 6)
    entry.credit(account("capital"), 6)
    entry.save!
    [[Accounting::Engine, Accounting.config.api, ".json"],
     [Accounting::Grape::Base.draw, Accounting.config.grape_api, ""]].each do |app, config, suffix|
      config.authenticate = proc { :reader }
      config.authorize = proc { current_user == :reader }
      response = Rack::MockRequest.new(app).get("/books/#{@north.id}/entries/#{entry.id}#{suffix}")
      lines = JSON.parse(response.body).fetch("amounts")
      expect(lines).to contain_exactly({"chosen" => ["accounting", "reader", "Cash"]}, include("side" => "credit"))
    end
  end

  class AccountingHost::ReceiptPresenter < ::Accounting::Grape::Presenters::Base
    expose :description, as: :receipt
    expose :format_hint

    def format_hint
      locals[:format_hint]
    end
  end

  it "the host mount selects the entry subclass scope and presenter" do
    north = @north
    [north, @south].each do |owner|
      receipt = Accounting::Receipt.new(book: owner, date: Date.current, description: owner.name)
      receipt.debit(account("cash"), 3)
      receipt.credit(account("capital"), 3)
      receipt.save!
    end
    config = Accounting.config.grape_api
    config.authenticate = proc { :reader }
    config.authorize = proc { |action, subject| action == :read && subject == Accounting::Receipt }
    api = Accounting::Grape::Base.draw(entries: false, book_accounts: false, statements: false) do
      mount Accounting::Grape::Resources::Entries.draw("receipts", show: false) {
        query_scope { |query| query.where(book: north) }
        set_presenter "AccountingHost::ReceiptPresenter"
      }
    end
    request = Rack::MockRequest.new(api)
    response = request.get("/receipts?format_hint=short")
    expect(response.status).to eq(200), response.body
    expect(JSON.parse(response.body)).to eq([{"receipt" => "North", "format_hint" => "short"}])
    expect(request.get("/receipts/#{@entries.first.id}").status).to eq(404)
  end

  it "applies the configured Grape prefix to the selected namespace only once" do
    config = Accounting.config.grape_api
    original = config.prefix
    config.prefix = "v1"
    config.authenticate = proc { :reader }
    config.authorize = proc { current_user == :reader }
    request = Rack::MockRequest.new(Accounting::Grape::Base.draw)
    path = "/books/#{@north.id}/entries"
    response = request.get("/v1#{path}")
    expect(response.status).to eq(200)
    expect(response["X-Entry-Reader"]).to eq("host")
    expect(request.get("/v1/books/#{@north.id}/statements")["X-Entry-Reader"]).to be_nil
    expect(request.get(path).status).to eq(404)
  ensure
    config.prefix = original
  end

  it "host selection applies to every resource without a book path parameter" do
    north = @north
    config = Accounting.config.grape_api
    config.authenticate = proc { :reader }
    config.authorize = proc { current_user == :reader }
    api = Accounting::Grape::Base.draw(namespace: "finance") do
      default_query_scope { |query| query.where(book: north) }
    end
    request = Rack::MockRequest.new(api)
    %w[entries book_accounts statements].each do |family|
      response = request.get("/finance/#{family}")
      expect(response.status).to eq(200)
      expect(JSON.parse(response.body).pluck("id").sort).to eq(north.public_send(family).ids.sort)
      expect(request.get("/finance/#{family}/#{@south.public_send(family).first.id}").status).to eq(404)
    end
  end

  it "applies the Book mount's resource choices independently of other groups" do
    config = Accounting.config.grape_api
    config.authenticate = proc { :reader }
    config.authorize = proc { current_user == :reader }
    api = Accounting::Grape::Base.draw(books: {entries: {show: false}, statements: false})
    request = Rack::MockRequest.new(api)
    path = "/books/#{@north.id}"
    expect(request.get("#{path}/entries").status).to eq(200)
    expect(request.get("#{path}/entries/#{@entries.first.id}").status).to eq(404)
    expect(request.get("#{path}/statements").status).to eq(404)
    expect(request.get("#{path}/book_accounts").status).to eq(200)
  end

  it "pages the same authorized statement selection through Plugins in Rails and Grape" do
    %w[Note-1 Note-2 Other].each { |number| @north.statements.create!(number: number, data: {x: 1}) }
    @south.statements.create!(number: "Note-0", data: {x: 1})
    [[Accounting::Engine, Accounting.config.api, ".json"],
     [Accounting::Grape::Base.draw, Accounting.config.grape_api, ""]].each do |app, config, extension|
      config.authenticate = proc { :reader }
      config.authorize = proc { current_user == :reader }
      path = "/books/#{@north.id}/statements#{extension}?search=Note&order_by=number%20asc&page=2&per_page=1"
      result = Rack::MockRequest.new(app).get(path)
      expect(result.status).to eq(200), result.body.first(160)
      expect(JSON.parse(result.body).pluck("number")).to eq(["Note-2"])
      expect(result["Total"].to_i).to eq(2)
    end
  end

  it "serves the scoped resources through Rails in HTML and JSON" do
    request = Rack::MockRequest.new(Accounting::Engine)
    check_readers(request, Accounting.config.api, ".json")
    %w[entries book_accounts statements].each do |family|
      path = "/books/#{@north.id}/#{family}"
      html = request.get(path)
      expect(html.status).to eq(200), html.body[0, 150]
      expect(html.body).to include("<table>")
      expect(request.get("#{path}/#{@north.public_send(family).first.id}").status).to eq(200)
    end
  end

  it "serves the same scoped resources through Grape" do
    check_readers(Rack::MockRequest.new(Accounting::Grape::Base.draw), Accounting.config.grape_api, "")
  end

  it "presents the normal side independently of the side of a posting" do
    allowance = Accounting::Accounts::Asset.create!(name: "Allowance", contra: true)
    create(:entry, book: @north, debit_account: allowance)
    rails = Rack::MockRequest.new(Accounting::Engine)
    grape = Rack::MockRequest.new(Accounting::Grape::Base.draw)
    [Accounting.config.api, Accounting.config.grape_api].each do |config|
      config.authenticate = proc { :reader }
      config.authorize = proc { current_user == :reader }
    end

    path = "/books/#{@north.id}/book_accounts"
    list = Nokogiri::HTML(rails.get(path).body)
    {account("cash") => "debit", account("capital") => "credit", allowance => "credit"}.each do |record, label|
      position = @north.book_accounts.find_by!(account: record)
      detail = "#{path}/#{position.id}"
      row = list.css("tbody tr").find { |tr| tr.at_css("a").text == position.id.to_s }
      expect(row.css("td").map(&:text)).to include(label)
      expect(Nokogiri::HTML(rails.get(detail).body).css("dd").map(&:text)).to include(label)
      expect(JSON.parse(rails.get("#{detail}.json").body).fetch("normal_side")).to eq(label)
      expect(JSON.parse(grape.get(detail).body).fetch("normal_side")).to eq(label)
    end
  end

  it "follows the host state in both readers and keeps a retained statement unchanged" do
    cash = account("cash")
    position = @north.book_accounts.find_by!(account: cash)
    movement = @north.entry_reviewed_entries.build
    movement.debit(cash, 9)
    movement.credit(account("capital"), 9)
    movement.save!
    statement = @north.statements.create!(data: {balance: position.cached_balance.to_s("F")})
    clients = [
      [Accounting::Engine, Accounting.config.api, ".json"],
      [Accounting::Grape::Base.draw, Accounting.config.grape_api, ""]
    ].map do |app, config, extension|
      config.authenticate = proc { :reader }
      config.authorize = proc { current_user == :reader }
      [Rack::MockRequest.new(app), extension]
    end

    [[nil, 15], [:verify!, 24], [:reopen!, 15]].each do |event, expected|
      movement.public_send(event) if event
      clients.each do |request, extension|
        read = lambda do |resource|
          response = request.get("/books/#{@north.id}/#{resource}#{extension}")
          expect(response.status).to eq(200)
          JSON.parse(response.body)
        end
        expect(read.call("entries/#{movement.id}")).to include("state" => movement.state, "posted" => movement.posted?, "posted_at" => nil)
        expect(read.call("book_accounts/#{position.id}").fetch("balance").to_d).to eq(expected)
        expect(read.call("statements/#{statement.id}").dig("data", "balance")).to eq("15.0")
      end
    end
  end

  it "shows an unfinished host entry without inventing a value or an account" do
    voucher = @north.entry_vouchers.build
    voucher.debit(nil, nil)
    voucher.save!
    path = "/books/#{@north.id}/entries/#{voucher.id}"
    [[Accounting::Engine, Accounting.config.api, ".json"],
     [Accounting::Grape::Base.draw, Accounting.config.grape_api, ""]].each do |app, config, suffix|
      config.authenticate = proc { :reader }
      config.authorize = proc { current_user == :reader }
      request = Rack::MockRequest.new(app)
      response = request.get(path + suffix)
      expect(response.status).to eq(200), response.body[0, 150]
      data = JSON.parse(response.body)
      expect(data).to include("state" => "draft", "posted" => false)
      expect(data.fetch("amounts").first).to include("account" => nil, "amount" => nil, "book_amount" => nil)
      expect(request.get(path).status).to eq(200) if app == Accounting::Engine
    end
  end

  it "host decides between resources in the same book" do
    readers = [
      [Rack::MockRequest.new(Accounting::Engine), Accounting.config.api, ".json"],
      [Rack::MockRequest.new(Accounting::Grape::Base.draw), Accounting.config.grape_api, ""]
    ]
    readers.each do |request, config, extension|
      config.authenticate = proc { :reader }
      config.authorize = proc { current_user == :reader && model_class_constant == Accounting::Entry }
      expect(request.get("/books/#{@north.id}/entries#{extension}").status).to eq(200)
      expect(request.get("/books/#{@north.id}/statements#{extension}").status).to eq(404)
      expect(request.get("/books/#{@north.id}/statements/#{@north.statements.first.id}#{extension}").status).to eq(404)
    end
  end

  def check_readers(request, config, extension)
    path = "/books/#{@north.id}/entries"
    north = @north
    config.authenticate = proc { nil }
    expect(request.get(path + extension).status).to eq(401)
    config.authenticate = proc { :reader }
    config.authorize = proc { current_user == :reader && params[:book_id].to_s == north.id.to_s }
    expect(request.get("/books/#{@south.id}/entries#{extension}").status).to eq(404)
    expect(request.get("#{path}/#{@entries.last.id}#{extension}").status).to eq(404)
    response = request.get("#{path}#{extension}?search=receipt")
    expect(response.status).to eq(200), response.body[0, 150]
    expect(JSON.parse(response.body).pluck("id")).to eq([@entries.first.id])
    expect(JSON.parse(request.get("#{path}#{extension}?search=other").body)).to be_empty
    sorted = request.get("/books/#{@north.id}/book_accounts#{extension}?order_by=id%20desc")
    expect(JSON.parse(sorted.body).pluck("id")).to eq(@north.book_accounts.order(id: :desc).pluck(:id))
    %w[entries book_accounts statements].each do |family|
      item = @north.public_send(family).first
      result = request.get("/books/#{@north.id}/#{family}/#{item.id}#{extension}")
      expect(result.status).to eq(200), result.body[0, 150]
      payload = JSON.parse(result.body)
      expect(payload.fetch("id")).to eq(item.id)
      expect(payload.fetch("book_id")).to eq(@north.id)
      case family
      when "entries"
        expect(payload.fetch("date")).to eq(item.date.iso8601)
        expect(payload.fetch("state")).to eq("posted")
        expect(payload.fetch("posted_at")).to be_present
        expect(payload.fetch("currency")).to eq("MYR")
        expect(payload.fetch("book_currency")).to eq("MYR")
        expect(payload.fetch("amounts").pluck("currency")).to eq(%w[MYR MYR])
        expect(payload.fetch("amounts").pluck("book_amount")).to eq(["15.0", "15.0"])
        expect(payload.fetch("amounts").pluck("side").sort).to eq(%w[credit debit])
        expect(payload.fetch("amounts").pluck("amount")).to eq(["15.0", "15.0"])
      when "statements"
        expect(payload.fetch("data")).to eq(item.data)
      when "book_accounts"
        expect(payload.fetch("account_id")).to eq(item.account_id)
        expect(payload.fetch("period")).to eq("from" => item.period.from&.iso8601, "to" => item.period.to&.iso8601)
        expect(payload.fetch("name")).to eq(item.account.name)
        expect(payload.fetch("normal_credit_balance")).to eq(item.account.normal_credit_balance)
        expect(payload.fetch("contra")).to eq(item.account.contra)
      end
    end
  end
end
