# frozen_string_literal: true

require "rails_helper"

class StatementClient < ActiveRecord::Base
  self.table_name = "departments"
  attr_accessor :issued_by
  class_attribute :deliveries, default: []

  accounting_statement_consumer do
    metadata { {client: name} }
    defaults do
      statement do
        book { issued_by }
      end
    end
    api do
      path "clients"
      finder { |key| find_by!(name: key) }
    end
    events do
      statement do
        created { |record| self.class.deliveries << [id, record.id] }
      end
    end
  end

  accounting_statement_callback :validate do |statement|
    statement.errors.add(:number, :blank) if statement.number.blank?
  end
end

class PublishedConsumer < ActiveRecord::Base
  self.table_name = "departments"
  has_many :accounting_statements, -> { where(number: "Published") }, as: :consumer,
           class_name: "Accounting::Statement", inverse_of: :consumer
  accounting_statement_consumer
end

class Accounting::TradeReport < Accounting::Statement
end

RSpec.describe "Statements for a consumer" do
  let(:client) { StatementClient.create!(name: "North") }
  let(:other) { StatementClient.create!(name: "South") }
  let(:book) { create(:book) }
  let(:report) { client.accounting_statement_trade_reports.create!(book: book, number: "N-01", data: {amount: 20}) }
  let(:unrelated) { other.accounting_statement_trade_reports.create!(book: book, number: "S-01", data: {amount: 30}) }

  it "lets a consumer with no books build, validate and retain a statement" do
    client.issued_by = book
    draft = client.build_accounting_statement(data: {total: 23})
    expect(draft.consumer).to eq(client)
    expect(draft.book).to eq(book)
    expect(draft).not_to be_valid
    draft.number = "N-01"
    expect { draft.save! }.to change { StatementClient.deliveries.length }.by(1)
    expect(StatementClient.deliveries.last).to eq([client.id, draft.id])
    expect(client.accounting_statements).to contain_exactly(draft)
    client.update!(name: "Renamed")
    expect(draft.reload.consumer_metadata).to eq("client" => "North")
    draft.consumer_metadata["client"] = "Replacement"
    expect(draft.save).to be(false)
    draft.reload
    expect(draft.update(consumer: other)).to be(false)
    expect(draft.reload.consumer_instance).to eq(client)
    expect { client.accounting_statements.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect(client.destroy).to be(false)
    expect(book.statements.create!(data: {total: 42}).consumer).to be_nil
  end

  it "retains the typed inverse, preserves the Book and sends nothing on rollback" do
    expect(report).to be_a(Accounting::TradeReport)
    expect(book.statements).to contain_exactly(report)
    result = Accounting::Statement.includes(:consumer_of_statement_client).find(report.id)
    expect(result.association(:consumer_of_statement_client)).to be_loaded
    expect(result.consumer_instance).to eq(client)
    expect do
      book.transaction do
        unrelated
        raise ActiveRecord::Rollback
      end
    end.not_to change { StatementClient.deliveries.length }
  end

  it "keeps the declared consumer scope when a registered subtype is selected" do
    reader = PublishedConsumer.create!
    hidden = Accounting::TradeReport.create!(consumer: reader, book: book, number: "Hidden", data: {total: 30})
    expect(reader.accounting_statement_trade_reports).to be_empty
    expect(reader.destroy).to be(false)
    api = Accounting::Grape::Base.draw(books: false, consumers: true)
    Accounting.config.grape_api.authenticate = proc { :reader }
    Accounting.config.grape_api.authorize = proc { true }
    path = "/consumers/published_consumers/#{reader.id}/trade_reports/#{hidden.id}"
    expect(Rack::MockRequest.new(api).get(path).status).to eq(404)
  end

  it "applies consumer selection to collections, members, searches and HTML links" do
    api = Accounting::Grape::Base.draw(books: false, consumers: true)
    report
    unrelated
    book.statements.create!(number: "Internal", data: {amount: 50})
    [[Accounting::Engine, Accounting.config.api, ".json"], [api, Accounting.config.grape_api, ""]].each do |app, config, suffix|
      config.authenticate = proc { :reader }
      config.authorize = proc { current_user == :reader }
      reader = Rack::MockRequest.new(app)
      path = "/consumers/clients/North/statements"
      list = reader.get("#{path}#{suffix}")
      expect(list.status).to eq(200), list.body
      expect(JSON.parse(list.body).pluck("id")).to eq([report.id])
      expect(JSON.parse(reader.get("#{path}#{suffix}?search=S-01").body)).to be_empty
      expect(reader.get("#{path}/#{unrelated.id}#{suffix}").status).to eq(404)
      expect(reader.get("#{path}/#{report.id}#{suffix}").status).to eq(200)
      if suffix.empty?
        expect(reader.get("/consumers/clients/North/trade_reports/#{unrelated.id}").status).to eq(404)
        expect(reader.get("/consumers/clients/North/trade_reports/#{report.id}").status).to eq(200)
      else
        html = reader.get(path)
        expect(html.body).to include("#{path}/#{report.id}")
        expect(reader.get("#{path}/#{report.id}").body).to include("N-01")
      end
    end
  end
end
