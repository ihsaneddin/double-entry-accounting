# frozen_string_literal: true

require "rails_helper"

class BranchReport < ActiveRecord::Base
  self.table_name = "departments"

  has_many :accounting_entries, -> { where(description: "Published") }, as: :reference,
           class_name: "Accounting::Entry", inverse_of: :reference
  accounting_reference
end

RSpec.describe "Participant resource selection" do
  let(:owner) { CostCentre.create!(name: "North") }
  let(:other) { CostCentre.create!(name: "South") }
  let(:book) { owner.accounting_book_managed_books.create!(name: "One", currency: "MYR") }
  let(:other_book) { other.accounting_books.create!(name: "Two", currency: "MYR") }
  let(:grape) { Accounting::Grape::Base.draw(entities: true, references: true, amount_references: true, attachables: true, attachment_targets: true) }

  def each_reader
    [[Accounting::Engine, Accounting.config.api, ".json"], [grape, Accounting.config.grape_api, ""]].each do |app, config, suffix|
      config.authenticate = proc { :reader }
      config.authorize = proc { current_user == :reader }
      yield Rack::MockRequest.new(app), config, suffix
    end
  end

  it "scopes target attachment readers independently of the same record as owner" do
    movement = create(:entry, book: book)
    link = movement.accounting_attachments.create!(target: owner)
    other_link = owner.accounting_attachments.create!(target: other)
    each_reader do |client, config, suffix|
      path = "/attachment_targets/parties/North/attachments"
      expect(JSON.parse(client.get(path + suffix).body).pluck("id")).to eq([link.id])
      expect(client.get("#{path}/#{link.id}#{suffix}").status).to eq(200)
      expect(client.get("#{path}/#{other_link.id}#{suffix}").status).to eq(404)
      expect(client.get("/attachment_targets/documents/North/attachments#{suffix}").status).to eq(404)
      expect(client.get("/attachment_targets/internal_units/#{owner.id}/attachments#{suffix}").status).to eq(404)
      if suffix.present?
        expect(client.get(path).status).to eq(200)
        expect(client.get("#{path}/#{link.id}").status).to eq(200)
      end
      config.authorize = proc { false }
      expect(client.get("#{path}/#{link.id}#{suffix}").status).to eq(404)
    end
  end

  it "reads only directly referenced lines through the amount participant" do
    entry = owner.build_accounting_entry(book: book)
    debit = entry.debit(account("cash"), 12, reference: owner)
    credit = entry.credit(account("capital"), 12, reference: other)
    entry.save!
    each_reader do |client, config, suffix|
      path = "/amount_references/allocations/North/amounts"
      expect(JSON.parse(client.get(path + suffix).body).pluck("id")).to eq([debit.id])
      expect(client.get("#{path}/#{debit.id}#{suffix}").status).to eq(200)
      expect(client.get("#{path}/#{credit.id}#{suffix}").status).to eq(404)
      expect(client.get("/amount_references/projects/North/amounts#{suffix}").status).to eq(404)
      if suffix.present?
        expect(client.get(path).status).to eq(200)
        expect(client.get("#{path}/#{debit.id}").status).to eq(200)
      end
      config.authorize = proc { false }
      expect(client.get("#{path}/#{debit.id}#{suffix}").status).to eq(404)
    end
  end

  it "reports the displayed period even when direct balance calls default to today" do
    ledger = create(:book, period: {from: Date.yesterday, to: Date.current})
    position = Accounting::CurrentPosition.create!(book: ledger, account: account("cash"))
    create(:entry, book: ledger, date: Date.yesterday, value: 20)
    create(:entry, book: ledger, date: Date.current, value: 5)
    expect(position.cached_balance).to eq(5)

    path = "/books/#{ledger.id}/book_accounts"
    each_reader do |client, _config, suffix|
      record = JSON.parse(client.get("#{path}/#{position.id}#{suffix}").body)
      expect(record.fetch("period")).to eq("from" => Date.yesterday.iso8601, "to" => Date.current.iso8601)
      expect(BigDecimal(record.fetch("balance").to_s)).to eq(25)
      member = JSON.parse(client.get("#{path}#{suffix}").body).find { |row| row["id"] == position.id }
      expect(member.fetch("balance")).to eq(record.fetch("balance"))
      next if suffix.empty?

      details = Nokogiri::HTML(client.get("#{path}/#{position.id}").body)
      expect(BigDecimal(details.css("dl dd").last.text)).to eq(25)
      list = Nokogiri::HTML(client.get(path).body)
      row = list.css("tbody tr").find { |tr| tr.at_css("a").text == position.id.to_s }
      expect(BigDecimal(row.css("td").last.text)).to eq(25)
    end
  end

  it "distinguishes two Books on the same reference and identifies the period of each balance" do
    day = Date.new(2026, 3, 1)
    book.update!(period: {from: day, to: day.next_day})
    other_book.update!(parent: book)
    create(:entry, book: book, reference: owner, date: day)
    create(:entry, book: other_book, reference: owner, date: day)

    each_reader do |client, _config, suffix|
      entries = client.get("/references/projects/North/entries#{suffix}")
      expect(JSON.parse(entries.body).pluck("book_id")).to match_array([book.id, other_book.id])
      local = client.get("/entities/units/North/books/#{book.id}/entries#{suffix}")
      expect(JSON.parse(local.body).pluck("book_id")).to eq([book.id])
      positions = client.get("/entities/units/North/books/#{book.id}/book_accounts#{suffix}")
      row = JSON.parse(positions.body).first
      expect(row.fetch("period")).to eq("from" => day.iso8601, "to" => day.next_day.iso8601)
      expect(row.fetch("book_id")).to eq(book.id)
      expect(row.fetch("account_id")).to eq(book.book_accounts.find(row.fetch("id")).account_id)
    end
  end

  it "searches, filters and sorts within the selected relationship while returning complete entries" do
    day = Date.new(2026, 3, 1)
    early = create(:entry, book: book, reference: owner, description: "Sale A", date: day)
    late = create(:entry, book: book, reference: owner, description: "Sale B", date: day + 1)
    create(:entry, book: book, description: "Refund", date: day, debit_account: account("expense"))
    create(:entry, book: other_book, reference: other, description: "Sale C", date: day)

    each_reader do |client, _config, suffix|
      ["/entities/units/North/books/#{book.id}/entries", "/references/projects/North/entries"].each do |path|
        get = lambda do |params|
          response = client.get("#{path}#{suffix}?#{params}")
          expect(response.status).to eq(200), response.body
          JSON.parse(response.body)
        end
        expect(get.call("search=Sale&filter[date_lteq]=#{day}").pluck("id")).to eq([early.id])
        expect(get.call("search=Sale&filter[amounts_generic_cont]=ignored&sort=date%20asc").pluck("id")).to eq([early.id, late.id])
        expect(get.call("filter[description_eq]=Sale%20B").pluck("id")).to eq([late.id])
        expect(get.call("search=Sale&sort=description%20desc").pluck("id")).to eq([late.id, early.id])
        result = get.call("filter[amounts_book_account_account_name_eq]=Cash&sort[]=amounts_amount%20asc&sort[]=date%20desc")
        expect(result.pluck("id")).to eq([late.id, early.id])
        expect(result.first.fetch("amounts").pluck("side")).to contain_exactly("credit", "debit")
      end
      response = client.get("/books/#{book.id}/book_accounts#{suffix}?sort=account_name%20desc")
      names = JSON.parse(response.body).pluck("name")
      expect(names.size).to eq(3)
      expect(names).to eq(names.sort.reverse)
    end
  end

  it "exposes the same participant searches in HTML and both JSON readers" do
    book
    owner.accounting_books.create!(name: "Unrelated", currency: "MYR")
    attachment = owner.accounting_attachments.create!
    paths = {
      "/entities/units/North/books" => ["One", book],
      "/attachables/documents/North/attachments" => [attachment.id, attachment]
    }

    each_reader do |client, _config, suffix|
      paths.each do |path, (term, record)|
        response = client.get("#{path}#{suffix}?search=#{term}")
        expect(JSON.parse(response.body).pluck("id")).to eq([record.id])
        expect(JSON.parse(client.get("#{path}#{suffix}?search=absent").body)).to be_empty
        next if suffix.empty?

        html = client.get("#{path}?search=#{term}")
        expect(html.status).to eq(200)
        expect(html.body).to include('name="search"', %(value="#{term}"))
      end
    end
  end

  it "intersects host, participant, Book and search choices on lists and direct reads" do
    config = Accounting.config.grape_api
    config.authenticate = proc { :reader }
    config.authorize = proc { current_user == :reader }
    allowed = create(:entry, book: book, reference: owner, description: "Public sale")
    hidden = create(:entry, book: book, reference: owner, description: "Private sale")
    elsewhere = create(:entry, book: other_book, reference: other, description: "Public sale")
    evidence = owner.accounting_attachments.create!
    excluded = owner.accounting_attachments.create!
    selected_book = book
    api = Accounting::Grape::Base.draw(entities: true, references: true, amount_references: true, attachables: true, attachment_targets: true) do
      default_query_scope do |query|
        case
        when query.klass <= Accounting::Entry then query.where(description: "Public sale")
        when query.klass <= Accounting::Book then query.where(id: selected_book.id)
        when query.klass <= Accounting::Attachment then query.where(id: evidence.id)
        else query
        end
      end
    end
    request = Rack::MockRequest.new(api)
    expect(request.get("/books/#{other_book.id}/entries/#{allowed.id}").status).to eq(404)
    ["/books/#{book.id}/entries", "/entities/units/North/books/#{book.id}/entries",
     "/references/projects/North/entries"].each do |path|
      expect(JSON.parse(request.get("#{path}?search=sale").body).pluck("id")).to eq([allowed.id])
      expect(JSON.parse(request.get("#{path}?search=missing").body)).to be_empty
      expect(request.get("#{path}/#{allowed.id}").status).to eq(200)
      expect(request.get("#{path}/#{hidden.id}").status).to eq(404)
      expect(request.get("#{path}/#{elsewhere.id}").status).to eq(404)
    end
    expect(request.get("/entities/units/North/books/#{other_book.id}/entries/#{elsewhere.id}").status).to eq(404)
    expect(JSON.parse(request.get("/entities/units/South/books").body)).to be_empty
    expect(request.get("/entities/units/South/books/#{other_book.id}").status).to eq(404)
    path = "/attachables/documents/North/attachments"
    expect(JSON.parse(request.get(path).body).pluck("id")).to eq([evidence.id])
    expect(request.get("#{path}/#{excluded.id}").status).to eq(404)
  end

  it "scopes both collections and members by the relationship, including when the same object has both roles" do
    manual = create(:entry, book: book, description: "Manual")
    receipt = create(:entry, book: other_book, reference: owner, description: "Receipt")
    statement = book.statements.create!(data: {total: 10})
    position = book.book_accounts.find_by!(account: account("cash"))
    attachment = owner.accounting_attachments.create!
    foreign = other.accounting_attachments.create!
    paths = {
      "/entities/units/North/books" => [book, other_book],
      "/entities/units/North/books/#{book.id}/entries" => [manual, receipt],
      "/entities/units/North/books/#{book.id}/statements" => [statement, other_book.statements.create!(data: {total: 12})],
      "/entities/units/North/books/#{book.id}/book_accounts" => [position, other_book.book_accounts.first],
      "/references/projects/North/entries" => [receipt, manual],
      "/attachables/documents/North/attachments" => [attachment, foreign]
    }
    each_reader do |client, config, suffix|
      paths.each do |path, (allowed, forbidden)|
        result = client.get(path + suffix)
        expect(result.status).to eq(200), path
        ids = JSON.parse(result.body).pluck("id")
        expect(ids).to include(allowed.id)
        expect(ids).not_to include(forbidden.id)
        expect(client.get("#{path}/#{allowed.id}#{suffix}").status).to eq(200)
        expect(client.get("#{path}/#{forbidden.id}#{suffix}").status).to eq(404)
      end
      wrong = "/entities/units/North/books/#{other_book.id}/entries"
      expect(client.get("#{wrong}/#{receipt.id}#{suffix}").status).to eq(404)
      expect(JSON.parse(client.get("/references/projects/North/entries#{suffix}?search=Manual").body)).to be_empty
      expect(client.get("/references/projects/Missing/entries#{suffix}").status).to eq(404)
      expect(client.get("/references/units/North/entries#{suffix}").status).to eq(404)
      config.authorize = proc { false }
      expect(client.get("/references/projects/North/entries/#{receipt.id}#{suffix}").status).to eq(404)
    end
  end

  it "retains the host collection when building dependent paths and serving both readers" do
    source = BranchReport.create!(name: "Report")
    visible = create(:entry, book: book, reference: source, description: "Published")
    hidden = create(:entry, book: book, reference: source, description: "Internal")
    expect(source.accounting_entries).to contain_exactly(visible)
    expect(source.accounting_amounts_through_entries).to match_array(visible.amounts)
    expect(Accounting::Entry.includes(:reference_of_branch_report).find(visible.id).reference_instance).to eq(source)

    each_reader do |client, _config, suffix|
      path = "/references/branch_reports/#{source.id}/entries"
      expect(JSON.parse(client.get(path + suffix).body).pluck("id")).to eq([visible.id])
      expect(client.get("#{path}/#{hidden.id}#{suffix}").status).to eq(404)
    end
  end

  it "lets two host mounts choose different references for the same resource" do
    first = create(:entry, book: book, reference: owner)
    second = create(:entry, book: book, reference: other)
    decisions = []
    config = Accounting.config.grape_api
    config.authenticate = proc { :reader }
    config.authorize = proc { |action, subject| decisions << [action, subject, current_reference] }
    api = Accounting::Grape::Base.draw(entries: false, book_accounts: false, statements: false) do
      {"sales" => "North", "returns" => "South"}.each do |path, name|
        mount Accounting::Grape::Reference::Base.draw(namespace: path) {
          helpers do
            define_method(:reference_type) { "projects" }
            define_method(:reference_id) { name }
          end
        }
      end
    end
    client = Rack::MockRequest.new(api)
    expect(JSON.parse(client.get("/sales/entries?reference_id=South").body).pluck("id")).to eq([first.id])
    expect(JSON.parse(client.get("/returns/entries").body).pluck("id")).to eq([second.id])
    expect(client.get("/sales/entries/#{second.id}").status).to eq(404)
    expect(decisions).to eq([[:read, Accounting::Entry, owner], [:read, Accounting::Entry, other],
                             [:read, Accounting::Entry, owner]])
  end

  it "uses the declared type for links from each participant, including an Entry and its individual Amount" do
    unit = RegionalUnit.create!(name: "North")
    movement = create(:entry, book: book, reference: unit, description: "Receipt")
    line = movement.amounts.first
    evidence = movement.accounting_attachments.create!
    supporting = line.accounting_attachments.create!
    expect(unit.accounting_entity_config.type).to eq("regional_unit")
    expect(unit.accounting_reference_config.api.path).to eq("regional_units")
    each_reader do |client, _config, suffix|
      [[movement, evidence, supporting], [line, supporting, evidence]].each do |record, own_item, other_item|
        role = record.accounting_attachable_config
        expect(role.type).to eq(record.class.accounting_attachable_config.type)
        path = "/attachables/#{role.api.path}/#{record.id}/attachments"
        expect(JSON.parse(client.get(path + suffix).body).pluck("id")).to eq([own_item.id])
        expect(client.get("#{path}/#{other_item.id}#{suffix}").status).to eq(404)
      end
    end
  end

  it "honors disabled participant APIs even when the named record exists" do
    unit = InternalUnit.create!(name: "Private")
    each_reader do |client, _config, suffix|
      %w[entities/books references/entries attachables/attachments].each do |pair|
        scope, resource = pair.split("/")
        expect(client.get("/#{scope}/internal_units/#{unit.id}/#{resource}#{suffix}").status).to eq(404)
      end
    end
  end

  it "uses registered subtype mounts and keeps the Rails member links in the selected scope" do
    receipt = owner.accounting_entry_receipts.create!(book: book, state: "pending")
    create(:entry, book: book, reference: owner)
    owner.accounting_attachments.create!
    each_reader do |client, _config, suffix|
      if suffix.empty?
        result = client.get("/references/projects/North/receipts")
        expect(JSON.parse(result.body).pluck("id")).to eq([receipt.id])
        expect(client.get("/entities/units/North/managed_books/#{book.id}").status).to eq(200)
      else
        %w[/references/projects/North/entries /entities/units/North/books /attachables/documents/North/attachments].each do |path|
          page = client.get(path)
          expect(page.status).to eq(200)
          link = Nokogiri::HTML(page.body).at_css("table a")["href"]
          expect(link).to start_with("#{path}/")
          expect(client.get(link).status).to eq(200)
        end
      end
    end
  end
end
