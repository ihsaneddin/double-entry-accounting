# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Entry lifecycle" do
  before do
    @book = create(:book)
    @cash = account("cash")
    @entry = @book.entry_adjustments.build(date: Date.current.prev_day)
    @entry.debit(@cash, 15)
    @entry.credit(account("revenue"), 15)
    @entry.save!
    @position = @book.book_accounts.find_by!(account: @cash)
  end

  it "keeps an unfinished voucher outside the books until its complete movement can be approved" do
    parent = create(:book)
    @book.update!(parent: parent)
    voucher = @book.entry_vouchers.create!
    line = voucher.amounts.build
    voucher.save!
    expect(parent.subtree_amounts).to include(line)
    expect(voucher.reload.approve).to be(false)
    expect(voucher.errors[:debit_amounts]).to be_present
    expect(voucher.errors[:credit_amounts]).to be_present
    expect(voucher.amounts.first.errors.attribute_names).to include(:account, :amount, :side)
    expect(voucher.reload).to be_draft
    expect(voucher).not_to be_posted

    voucher.amounts.first.assign_attributes(side: :debit, account: @cash, amount: 80)
    voucher.credit(account("revenue"), 100)
    voucher.save!
    expect(voucher.reload.approve).to be(false)
    expect(voucher.errors.of_kind?(:base, :unbalanced)).to be(true)
    expect(@position.cached_balance).to eq(0)
    expect(parent.subtree_entries.posted).to be_empty
    expect { voucher.reverse! }.to raise_error(ActiveRecord::RecordNotSaved)

    voucher.debit(account("accounts_receivable"), 20)
    voucher.approve!
    expect(voucher.reload).to be_posted
    expect(voucher.posted_at).to be_nil
    expect(@position.cached_balance).to eq(80)
    expect(parent.subtree_entries.posted).to contain_exactly(voucher)
    expect(@book.account_assets.balance).to eq(100)
    expect(@book.account_revenues.balance).to eq(100)
    expect(parent.subtree_book_accounts.trial_balance).to be_zero

    voucher.reopen!
    voucher.debit_amounts.find(line.id).account = nil
    voucher.save!
    expect(voucher.reload.approve).to be(false)
    expect(@position.cached_balance).to be_zero
    expect(@book.account_revenues.balance).to be_zero
    expect(parent.subtree_book_accounts.trial_balance).to be_zero
  end

  it "revalidates even unchanged host amounts in the target state before publishing" do
    voucher = @book.entry_vouchers.build
    voucher.amount_documented_debits.build(account: @cash, amount: 5)
    voucher.credit(account("capital"), 5)
    voucher.save!
    seen = []
    bus = Accounting::Entry.eventable_bus
    subscriber = bus.subscribe(:accounting_entry, :"state.approved") { |event| seen << event[:state] }
    expect(voucher.reload.approve).to be(false)
    expect(voucher.amounts.detect(&:debit?).errors[:accounting_attachments]).to be_present
    expect(seen).to be_empty
    expect(@position.cached_balance).to eq(0)
    voucher.amount_documented_debits.first.accounting_attachments.build(metadata: {note: "receipt"})
    voucher.approve!
    expect(voucher).to be_after_state_approved
    expect(seen).to eq(["A"])
    expect(@position.cached_balance).to eq(5)
  ensure
    bus.instance(:accounting_entry).unsubscribe(subscriber) if subscriber
  end

  it "keeps the declared states separate from an unfinished movement" do
    klass = Accounting::Voucher
    voucher = @book.entry_vouchers.build
    voucher.debit(@cash, 9)
    voucher.save!
    expect(klass.posted_states).to eq([:approved])
    expect(Accounting::Entry.posted_states).to eq([:posted])
    expect { klass.posted_states << :draft }.to raise_error(FrozenError)
    expect { klass.posted_states = [:draft] }.to raise_error(NoMethodError)
    expect(voucher.approve).to be(false)
    expect(voucher.reload).not_to be_posted
    expect(@book.entries.posted).to be_empty
    expect(@position.cached_balance).to be_zero
    expect(@book.trial_balance).to be_zero
    expect { voucher.reverse! }.to raise_error(ActiveRecord::RecordNotSaved)
  end

  it "keeps a pending entry out of balances until posted" do
    expect(@entry).to be_pending
    expect(@entry.posted_at).to be_nil
    expect(@book.entries.pending.to_a).to eq([@entry])
    expect(@position.cached_balance).to eq(0)
    expect(@position.debits_balance).to eq(0)
    expect(@book.account_assets.balance).to eq(0)
    expect(@position.amounts.posted).to be_empty
    expect { @entry.reverse! }.to raise_error(ActiveRecord::RecordNotSaved)

    expect(@entry.post(confirmed: false)).to be_falsey
    expect(@entry.current_state_transition).to be_nil
    expect(@entry.update(state: "posted")).to be_falsey
    expect(@entry.reload).to be_pending
    @entry.post!(confirmed: true)
    expect(@entry).to be_after_state_posted
    expect(@entry.current_state_transition).to be_nil
    expect(@entry.reload).to be_posted
    expect(@entry.posted_at).to be_present
    expect(@book.entries.posted.to_a).to eq([@entry])
    expect(@position.cached_balance).to eq(15)
    expect(@book.account_assets.balance).to eq(15)
    expect(@position.debits_balance).to eq(15)
    expect(@position.balance(to: @entry.date)).to eq(15)
    expect(@position.balance(to: @entry.date.prev_day)).to eq(0)
    expect(@book.trial_balance).to be_zero
    expect(@entry.post(confirmed: true)).to be_falsey
    expect(@entry.update(state: "pending")).to be_falsey
  end

  it "blocks posting when equal totals include invalid amounts and retries after correction" do
    entry = @book.entries.build(state: :pending)
    entry.debit(@cash, -1)
    entry.debit(@cash, 11)
    entry.credit(account("revenue"), 10)
    entry.save!
    expect(entry.reload.post).to be(false)
    expect(entry).to be_pending
    expect(entry.debit_amounts.detect { |line| line.amount.negative? }.errors[:amount]).to be_present
    expect(entry.posted_at).to be_nil
    expect(@position.cached_balance).to be_zero
    entry.debit_amounts.detect { |line| line.amount.negative? }.mark_for_destruction
    entry.credit_amounts.first.amount = 11
    entry.post!
    expect(@position.cached_balance).to eq(11)
    expect(@book.trial_balance).to be_zero
  end

  it "posting obeys book closings and transition guards" do
    expect(@entry.update(state: "posted")).to be_falsey
    @entry.reload
    @book.update!(closings: [{through: @entry.date}])
    expect(@entry.post(confirmed: true)).to be_falsey
    expect(@entry.reload).to be_pending
    expect(@position.balance).to eq(0)
  end

  it "host posting rules apply to direct creation and reversals" do
    bypass = @book.entry_adjustments.build(state: "posted")
    bypass.debit(@cash, 15)
    bypass.credit(account("revenue"), 15)
    expect(bypass.save).to be_falsey
    expect(bypass.errors[:state]).to be_present
    expect(@position.cached_balance).to eq(0)

    @entry.post!(confirmed: true)
    expect { @entry.reverse! }.to raise_error(ActiveRecord::RecordNotSaved)
    reversal = @entry.build_reversal
    expect(reversal).to be_new_record
    reversal.save!
    expect(reversal).to be_an_instance_of(Accounting::Adjustment)
    expect(reversal).to be_pending
    expect(reversal.posted_at).to be_nil
    expect(@position.cached_balance).to eq(15)
    expect(reversal.post(confirmed: false)).to be_falsey
    expect(@position.balance).to eq(15)
    reversal.post!(confirmed: true)
    expect(@position.cached_balance).to eq(0)
  end

  it "a host state belongs to its entry class and publishes once" do
    klass = Accounting::ReviewedEntry
    expect(Accounting::Entry).not_to respond_to(:reviewing)
    expect(Accounting::Adjustment).not_to respond_to(:reviewing)
    seen = []
    bus = klass.eventable_bus
    subscriber = bus.subscribe(:accounting_entry, :"state.reviewing") { |event| seen << event[:object].id }
    entry = @book.entry_reviewed_entries.build(state: "pending")
    entry.debit(@cash, 7)
    entry.credit(account("revenue"), 7)
    expect(entry.save).to be_falsey
    expect(entry.errors[:state]).to be_present
    entry.state = "reviewing"
    expect(entry).to be_state_will_be_reviewing
    entry.save!
    expect(entry).to be_after_state_reviewing
    expect(@book.entry_reviewed_entries.reviewing.to_a).to eq([entry])
    expect(seen).to eq([entry.id])
    expect(entry.post(confirmed: true)).to be_falsey
    entry.approve!
    expect(entry.post(confirmed: false)).to be_falsey
    expect(@position.balance).to eq(0)
    entry.post!(confirmed: true)
    expect(@position.balance).to eq(7)
    expect(seen).to eq([entry.id])
  ensure
    bus.instance(:accounting_entry).unsubscribe(subscriber) if subscriber
  end

  it "posted states belong to the entry class" do
    entry = @book.entry_reviewed_entries.build
    entry.debit(@cash, 7)
    entry.credit(account("revenue"), 7)
    entry.save!
    entry.approve!
    entry.post!(confirmed: true)
    posted_at = entry.reload.posted_at
    expect(@position.cached_balance).to eq(7)

    entry.verify!
    expect(entry.reload).to be_verified
    expect(entry).to be_posted
    expect(entry.posted_at).to eq(posted_at)
    expect(Accounting::Entry.posted_states).to eq([:posted])
    expect(Accounting::Adjustment.posted_states).to eq([:posted])
    expect(@book.entries.with_state(:posted)).to be_empty
    expect(@book.entries.posted.to_a).to eq([entry])
    expect(@book.entry_reviewed_entries.posted.to_a).to eq([entry])
    expect(@position.debits_balance).to eq(7)
    expect(@book.account_assets.balance).to eq(7)
    expect { entry.reverse! }.to raise_error(ActiveRecord::RecordNotSaved)
    expect(entry.build_reversal).to be_reviewing

    entry.reopen!
    expect(entry.reload).not_to be_posted
    expect(entry.metadata.posted_at).to eq(posted_at)
    expect(entry.metadata.verified_at).to be_present
    expect(@book.entries.posted).to be_empty
    expect(@position.cached_balance).to eq(0)
    expect { entry.reverse! }.to raise_error(ActiveRecord::RecordNotSaved)
  end

  it "host transition into a posted state obeys the book" do
    entry = @book.entry_reviewed_entries.build
    entry.debit(@cash, 8)
    entry.credit(account("revenue"), 8)
    entry.save!
    expect(@position.cached_balance).to eq(0)
    @book.update!(closings: [{through: entry.date}])
    expect(entry.verify).to be_falsey
    expect(entry.metadata.verified_at).to be_nil
    expect(entry.reload).to be_reviewing
    expect(entry.posted_at).to be_nil
    @book.update!(closings: [])
    entry.verify!
    expect(entry.reload).to be_posted
    expect(entry.metadata.posted_at).to be_nil
    expect(entry.metadata.verified_at).to be_present
    expect(Accounting::Entry.new.metadata).not_to respond_to(:verified_at)
    expect(Accounting::Entry.column_names).not_to include("posted_at")
    expect(@position.cached_balance).to eq(8)
    expect(@book.subtree_book_accounts.where(account: @cash).trial_balance).to eq(8)
    expect(@position.each_amount_with_balance.first.last).to eq(8)
  end

  it "uses the declaring class's states for every balance reader, independent of timestamps" do
    movement = @book.entry_reviewed_entries.build
    movement.debit(@cash, 7)
    movement.credit(account("capital"), 7)
    movement.save!
    movement.verify!
    expect(movement.reload.metadata.posted_at).to be_nil
    expect(@position.cached_balance).to eq(7)

    movement.reopen!
    expect(movement).not_to be_posted
    expect(@position.cached_balance).to eq(0)
    expect(@position.debits_balance).to eq(0)
    expect(@position.each_amount_with_balance.to_a).to be_empty
    expect(@book.account_assets.balance).to eq(0)
    expect(@book.subtree_book_accounts.where(account: @cash).trial_balance).to eq(0)
    expect { movement.reverse! }.to raise_error(ActiveRecord::RecordNotSaved)

    movement.verify!
    expect(@position.cached_balance).to eq(7)
    expect(@book.entries.posted).to contain_exactly(movement)
  end

  it "posted event is emitted only after commit" do
    seen = []
    bus = Accounting::Entry.eventable_bus
    subscriber = bus.subscribe(:accounting_entry, :"state.posted") { |event| seen << event[:object].id }
    Accounting::Entry.transaction do
      @entry.post!(confirmed: true)
      expect(seen).to be_empty
      raise ActiveRecord::Rollback
    end
    expect(seen).to be_empty
    @entry.reload.post!(confirmed: true)
    expect(seen).to eq([@entry.id])
  ensure
    bus.instance(:accounting_entry).unsubscribe(subscriber) if subscriber
  end

  it "date selection is independent of the posting state" do
    day = @entry.date
    dated = @position.amounts.during(from: day, to: day)
    expect(dated.sum(:book_amount)).to eq(15)
    expect(dated.posted).to be_empty
    expect(@position.cached_balance).to eq(0)
    @entry.post!(confirmed: true)
    expect(dated.posted.sum(:book_amount)).to eq(15)
    expect(@position.cached_balance).to eq(15)
  end

  it "events retain the transition and reach both subscriptions" do
    bus = Accounting::Entry.eventable_bus
    family = []
    specific = []
    general = bus.subscribe(:accounting_entry, :"state.pending") { |event| family << event[:state] }
    typed = bus.subscribe(:accounting_entry, :"adjustment_state.pending") do |event|
      specific << [event[:object].id, event[:changes]["state"].last]
    end
    entry = @book.entry_adjustments.build
    entry.debit(@cash, 2)
    entry.credit(account("revenue"), 2)
    Accounting::Entry.transaction do
      entry.save!
      entry.post!(confirmed: true)
      expect(family).to be_empty
      expect(specific).to be_empty
    end
    expect(family).to eq(["pending"])
    expect(specific).to eq([[entry.id, "pending"]])
  ensure
    bus.instance(:accounting_entry).unsubscribe(general) if general
    bus.instance(:accounting_entry).unsubscribe(typed) if typed
  end

  it "rollback keeps the amounts and allows the same entry to retry" do
    entry = @book.entries.build
    entry.debit(@cash, 6)
    entry.credit(account("capital"), 6)
    Accounting::Entry.transaction { entry.save!; raise ActiveRecord::Rollback }
    expect(entry.posted_at).to be_nil
    expect(entry.amounts.size).to eq(2)
    entry.save!
    Accounting::Entry.transaction { @entry.post!(confirmed: true); raise ActiveRecord::Rollback }
    expect(@entry).to be_pending
    expect(@entry.posted_at).to be_nil
    @entry.post!(confirmed: true)
    expect(@position.balance).to eq(21)
  end

  it "restores the original state and host metadata after multiple transitions roll back" do
    entry = @book.entry_reviewed_entries.build
    entry.debit(@cash, 7)
    entry.credit(account("capital"), 7)
    entry.save!
    original_version = entry.lock_version
    notifications = []
    bus = Accounting::Entry.eventable_bus
    listener = bus.subscribe(:accounting_entry, :"state.verified") { |event| notifications << event[:state] }

    Accounting::Entry.transaction do
      entry.verify!
      expect(@position.cached_balance).to eq(7)
      entry.reopen!
      raise ActiveRecord::Rollback
    end
    expect(entry).to be_reviewing
    expect(entry.metadata.verified_at).to be_nil
    expect(entry.lock_version).to eq(original_version)
    expect(@position.cached_balance).to eq(0)
    expect(notifications).to be_empty
    entry.verify!
    expect(@position.cached_balance).to eq(7)
    expect(notifications).to eq(["verified"])
  ensure
    bus.instance(:accounting_entry).unsubscribe(listener) if listener
  end

  it "ordinary posting defaults to the current accounting day" do
    entry = @book.entries.build
    entry.debit(@cash, 12)
    entry.credit(account("capital"), 12)
    entry.save!
    expect(entry.date).to eq(Date.current)
    expect(Accounting::Entry.type_for_attribute("date").type).to eq(:date)
    expect(entry).to be_posted
    expect(entry.posted_at).to be_present
    expect(@position.balance).to eq(12)
  end
end
