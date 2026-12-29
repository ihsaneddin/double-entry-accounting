# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Accounting writes" do
  it "equal movements remain independent on concurrent first use" do
    owner = create(:book)
    gate = Queue.new
    writers = 2.times.map do
      Thread.new do
        Accounting::Book.connection_pool.with_connection do
          entry = Accounting::Book.find(owner.id).entries.build(date: Date.current)
          entry.debit(account("cash"), 5)
          entry.credit(account("capital"), 5)
          gate.pop
          entry.save!
          entry.id
        end
      end
    end
    writers.size.times { gate << true }
    expect(writers.map(&:value).uniq.size).to eq(2)
    expect(owner.book_accounts.count).to eq(2)
    expect(owner.book_accounts.find_by!(account: account("cash")).balance).to eq(10)
  end

  it "reuses a position established while a proposed position awaits validation" do
    owner = create(:book)
    later = build(:entry, book: owner, value: 10)
    # Pause after the initial lookup, then let a second connection commit its movement.
    allow(owner).to receive(:book_account_for).and_wrap_original do |lookup, account_id, &fallback|
      candidate = lookup.call(account_id, &fallback)
      if candidate.new_record? && account_id == account("cash").id
        Thread.new do
          Accounting::Book.connection_pool.with_connection do
            create(:entry, book: Accounting::Book.find(owner.id), value: 20)
          end
        end.value
      end
      candidate
    end

    later.save!
    expect(owner.entries.count).to eq(2)
    expect(owner.book_accounts.count).to eq(2)
    expect(owner.account_assets.balance).to eq(30)
    expect(owner.trial_balance).to be_zero
  end

  it "repeated startup preserves existing accounts and accepts duplicate names" do
    config = Accounting.config.models.account
    original_path = config.definitions_path
    path = Rails.root.join("more.yml")
    path.write(<<~YAML)
      accounts:
        cash: {name: Money, type: Accounting::Accounts::Revenue}
        second_cash: {name: Cash, type: Accounting::Accounts::Asset}
        accumulated: {name: Accumulated depreciation, type: Accounting::Equipment, contra: true}
    YAML
    config.definitions_path = path
    2.times { Accounting::Account.instance_exec(&config.default_accounts_builder) }
    expect(account("cash").name).to eq("Cash")
    expect(account("cash").balance_for(10, 0)).to eq(10)
    expect(account("second_cash")).not_to eq(account("cash"))
    expect(account("accumulated")).to be_an_instance_of(Accounting::Equipment)
    expect(account("accumulated")).to be_contra
    expect(account("accumulated").category).to eq("asset")
    expect(account("accumulated").balance_for(0, 10)).to eq(10)
    expect(Accounting::Account.where(definition_key: "second_cash").count).to eq(1)
    path.write(<<~YAML)
      accounts:
        another: {name: Another, type: Accounting::Accounts::Revenue}
        bad: {name: Bad, type: Accounting::Entry}
    YAML
    expect { Accounting::Account.instance_exec(&config.default_accounts_builder) }.to raise_error(ActiveModel::ValidationError)
    expect(Accounting::Account.exists?(definition_key: "another")).to be_falsey
  ensure
    config.definitions_path = original_path
  end

  it "reassigning one account changes only that participation" do
    owner = create(:book)
    entry = create(:entry, book: owner, value: 15, credit_account: account("revenue"))
    cash = owner.book_accounts.find_by!(account: account("cash"))
    expect(cash.cached_balance).to eq(15)
    line = entry.amounts.load.detect(&:debit?)
    line.account_id = account("accounts_receivable").id
    entry.save!
    expect(cash.cached_balance).to eq(0)
    expect(line.reload.book_account.cached_balance).to eq(15)
    expect(owner.book_accounts.count).to eq(3)
  end

  it "reloading discards a pending account change" do
    owner = create(:book)
    entry = owner.entries.build(date: Date.current)
    line = entry.debit(account("cash"), 4)
    entry.credit(account("capital"), 4)
    entry.save!
    line.account = account("expense")
    expect(line.reload.account).to eq(account("cash"))
    expect(line.account_id).to eq(account("cash").id)
  end

  it "stale writer cannot move amounts out of a closed period" do
    owner = create(:book)
    day = Date.new(2026, 7, 5)
    entry = owner.entries.build(date: day)
    entry.debit(account("cash"), 7)
    entry.credit(account("capital"), 7)
    entry.save!
    stale = Accounting::Entry.find(entry.id)
    entry.update!(date: day.prev_day)
    owner.update!(closings: [{through: day.prev_day}])
    stale.amounts.load.each { |line| line.amount = 9 }
    expect { stale.save! }.to raise_error(ActiveRecord::StaleObjectError)
    expect(entry.amounts.reload.map(&:amount)).to eq([7, 7])
  end
end
