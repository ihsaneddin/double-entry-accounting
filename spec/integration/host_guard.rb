# frozen_string_literal: true

# Cross-repository check. Run bin/test --package spec/integration/host_guard.rb
# against the original Plugins source and again with the dispatcher change.
require "rails_helper"

class Accounting::CustodyEntry < Accounting::Entry
  state_machine :state, initial: :pending
  event_guard :post do |*documents, approved: false, **options|
    self.description = [documents, approved, options].inspect
    approved
  end
end

RSpec.describe "Host posting approval" do
  it "sends the exact documents, approval and options through the installed dispatcher" do
    expect(Accounting::Engine.root.to_s).to start_with(ENV.fetch("ACCOUNTING_PACKAGE"))
    book = create(:book)
    entry = book.entry_custody_entries.build
    entry.debit(account("cash"), 10)
    entry.credit(account("capital"), 10)
    entry.save!
    expect(entry.post("A", approved: false)).to be(false)
    expect(entry.reload).to be_pending
    expect(entry.post("A", "B", approved: true, category: "Income")).to be(true)
    expect(entry.reload.description).to eq([%w[A B], true, {category: "Income"}].inspect)
    expect(entry).to be_posted
    expect(book.account_assets.balance).to eq(10)
  end
end
