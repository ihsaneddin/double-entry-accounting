# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Engine reload", :reload do
  it "uses the host reference metadata on both records across reloads" do
    2.times do
      previous = JournalReference
      Rails.application.reloader.reload!
      expect(JournalReference).not_to equal(previous)
      unit = RegionalUnit.create!(name: "North")
      receipt = unit.build_accounting_entry(book: create(:book))
      debit = receipt.debit(account("cash"), 5, reference: unit)
      credit = receipt.credit(account("capital"), 5)
      receipt.save!
      unit.update!(name: "South")

      expect(receipt.reload.reference_metadata).to be_a(JournalReference)
      expect(receipt.reference_metadata.number).to eq(unit.id.to_s)
      expect(debit.reload.reference_metadata).to be_a(JournalReference)
      expect(debit.reference_metadata.description).to eq("Receipt")
      expect([receipt, debit].map { |record| record.reference_metadata.branch }).to eq(%w[North North])
      expect(credit.reload.reference_metadata).to be_nil
      [receipt, debit].each do |record|
        record.reference_metadata.branch = "Closed"
        expect(record.save).to be(false)
        expect(record.errors[:metadata]).to be_present
        expect(record.metadata.errors[:reference_metadata]).to be_present
        expect(record.reload.reference_metadata.branch).to eq("North")
      end
    end
  end

  it "resolves the current participant and fires each accounting effect once after reload" do
    2.times do
      Rails.application.reloader.reload!
      claim = ExpenseClaim.create!(book: create(:book), travel: 20, lodging: 0)
      ClaimDecision.create!(claim: claim, name: "approved")
      expect(claim.accounting_entries.sole).to be_posted
    end
  end

  it "delivers once to the reloaded concrete participant" do
    2.times do
      previous = RegionalUnit
      Rails.application.reloader.reload!
      expect(RegionalUnit).not_to equal(previous)
      unit = RegionalUnit.create!(name: "Branch")
      book = unit.build_accounting_book
      book.save!
      movement = unit.accounting_entry_reviewed_entries.build(book: book)
      expect(movement.description).to eq(unit.name)
      movement.description = ""
      expect(movement).not_to be_valid
      expect(movement.errors.details[:description]).to eq([{error: :blank}])
      movement.update!(description: "Review")
      expect(unit.notifications).to eq([[:opened, book.id], [:created, movement.id], [:saved, movement.id]])
      expect(Accounting::Entry.includes(:reference_of_regional_unit).find(movement.id).reference_instance).to eq(unit)
    end
  end

  it "draws the installed Grape readers from the reloaded host declarations" do
    original = Accounting.config.enabled_api
    Accounting.config.enabled_api = :grape
    Accounting.config.grape_api.authenticate = proc { :reader }
    Accounting.config.grape_api.authorize = proc { current_user == :reader }
    2.times do
      Rails.application.reloader.reload!
      Rails.application.reload_routes!
      unit = RegionalUnit.create!(name: "North")
      roles = Accounting::Models::Decorators
      [roles::AccountingEntity, roles::AccountingReference, roles::AccountingAmountReference, roles::AccountingAttachable, roles::AccountingAttachmentTarget, roles::AccountingStatementConsumer].each do |role|
        matches = role.registered_classes.select { |klass| klass.name == "RegionalUnit" }
        expect(matches).to eq([RegionalUnit])
      end
      book = unit.build_accounting_book
      book.save!
      receipt = unit.build_accounting_entry(book: book)
      debit = receipt.debit(account("cash"), 5, reference: unit)
      receipt.credit(account("capital"), 5)
      receipt.save!
      attachment = unit.accounting_attachments.create!
      link = debit.accounting_attachments.create!(target: unit)
      expect(unit.accounting_amounts_through_attachments).to contain_exactly(debit)
      expect(debit.accounting_attached_regional_units).to contain_exactly(unit)
      expect(link.reload.target_instance).to eq(unit)
      statement = unit.accounting_statements.create!(book: book, data: {total: 5})
      expect(unit.deliveries.count([unit.id, :received_statement, statement.id])).to eq(1)
      expect(unit.deliveries.count([unit.id, :statement, statement.id])).to eq(1)
      expect(statement.reload.consumer_instance).to eq(unit)
      client = Rack::MockRequest.new(Accounting::Engine)
      {
        "/entities/regional_units/#{unit.id}/books" => [book.id],
        "/entities/regional_units/#{unit.id}/books/#{book.id}/receipts" => [receipt.id],
        "/books/#{book.id}/managed_positions" => book.book_accounts.ids,
        "/consumers/regional_units/#{unit.id}/statements" => [statement.id],
        "/references/regional_units/#{unit.id}/receipts" => [receipt.id],
        "/amount_references/regional_units/#{unit.id}/amounts" => [debit.id],
        "/attachment_targets/regional_units/#{unit.id}/attachments" => [link.id],
        "/attachables/regional_units/#{unit.id}/attachments" => [attachment.id]
      }.each do |path, ids|
        result = client.get(path)
        expect(result.status).to eq(200), path
        expect(JSON.parse(result.body).pluck("id")).to match_array(ids)
      end
    end
  ensure
    Accounting.config.enabled_api = original
    Rails.application.reload_routes!
  end

  it "runs the balance action through a host worker and the reloaded position class" do
    config = Accounting.config.sidekiq
    previous = config.worker_class
    config.worker_class = "Accounting::HostWorker"
    Rails.application.reloader.reload!
    position = create(:book).book_accounts.create!(account: account("cash"))
    arguments = [position.id, "refresh_cached_balance", position.book_id]
    Accounting::BookAccountWorker.new.perform(*arguments)
    expect(Accounting::HostWorker.received).to eq([arguments.first(2)])
    expect(Accounting::BookAccountWorker.model).to equal(Accounting::BookAccount)
  ensure
    config.worker_class = previous
    Rails.application.reloader.reload!
  end

  it "applies host defaults on load and isolates each family's declarations" do
    models = Accounting.config.models
    states = models.entry.posted_states
    position_type = models.book.book_account_type
    Accounting.setup do |config|
      config.models.entry.posted_states = []
      config.models.book.book_account_type = "Accounting::ManagedPosition"
    end
    Rails.application.reloader.reload!

    expect(Accounting::Entry.posted_states).to be_empty
    expect(Accounting::ReviewedEntry.posted_states).to eq([:verified])
    expect(Accounting::Voucher.posted_states).to eq([:approved])
    expect(models.entry.posted_states).to be_empty
    book = Accounting::Book.create!(name: "Branch", currency: "MYR")
    voucher = book.entry_vouchers.build
    voucher.debit(account("cash"), 5)
    voucher.credit(account("capital"), 5)
    voucher.save!
    position = book.book_account_managed_positions.find_by!(account: account("cash"))
    expect(position.cached_balance).to be_zero
    voucher.approve!
    expect(book.entries.posted.ids).to eq([voucher.id])
    expect(position.cached_balance).to eq(5)
  ensure
    models.entry.posted_states = states
    models.book.book_account_type = position_type
    Rails.application.reloader.reload!
  end

  it "preserves classification and contra contributions in the generated family readers" do
    book = create(:book)
    machine = Accounting::Machine.create!(name: "Press")
    accumulated = Accounting::Machine.create!(name: "Depreciation", contra: true)
    entry = book.entries.build
    entry.debit(machine, 100)
    entry.credit(accumulated, 20)
    entry.credit(account("capital"), 80)
    entry.save!

    2.times do
      Rails.application.reloader.reload!
      current = Accounting::Book.find(book.id)
      expect(Accounting::Account.find(machine.id)).to be_an_instance_of(Accounting::Machine)
      expect(Accounting::Account.types).to include(Accounting::Accounts::Asset)
      expect(Accounting::Machine.family).to equal(Accounting::Accounts::Asset)
      expect(current.account_machines.balance).to eq(80)
      expect(current.account_assets.balance).to eq(80)
      expect(Accounting::Accounts::Asset.balance(book: current)).to eq(80)
      expect(current.trial_balance).to be_zero
    end
  end

  it "reloading the book rebuilds its hierarchy and host associations" do
    root = create(:book)
    child = create(:book, name: "Branch", parent: root)
    entry = child.entry_reviewed_entries.build
    entry.debit(account("cash"), 9)
    entry.credit(account("capital"), 9)
    entry.save!

    2.times do
      previous_book = Accounting::Book
      previous_hierarchy = previous_book.hierarchy_class
      previous_entry = Accounting::ReviewedEntry
      expect { Rails.application.reloader.reload! }.not_to output(/already initialized constant Accounting::BookHierarchy/).to_stderr
      expect(Accounting::Book).not_to equal(previous_book)
      expect(Accounting::ReviewedEntry).not_to equal(previous_entry)
      expect(Accounting::Book.hierarchy_class).not_to equal(previous_hierarchy)
      expect(Accounting::BookHierarchy).to equal(Accounting::Book.hierarchy_class)

      current = Accounting::Book.includes(:descendant_entries).find(root.id)
      expect(current.descendant_books.pluck(:id)).to eq([child.id])
      expect(current.descendant_entries.first).to be_an_instance_of(Accounting::ReviewedEntry)
      expect(current.subtree_entry_reviewed_entries.pluck(:id)).to eq([entry.id])
    end

    movement = Accounting::ReviewedEntry.find(entry.id)
    movement.verify!
    expect(movement.reload).to be_posted
    expect(movement.metadata.posted_at).to be_nil
    expect(movement.metadata.verified_at).to be_present
    expect(Accounting::Book.find(root.id).subtree_entries.posted.ids).to eq([entry.id])
    expect(Accounting::Book.find(child.id).account_assets.balance).to eq(9)
  end
end
