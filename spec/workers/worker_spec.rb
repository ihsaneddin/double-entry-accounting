# frozen_string_literal: true

require "rails_helper"

require "sidekiq/testing"

RSpec.describe "Balance refresh" do
  it "runs the host callbacks around a refresh, including cleanup on failure" do
    position = create(:book).book_accounts.create!(account: account("cash"))
    config = Accounting.config.sidekiq
    original = config.callbacks
    calls = []
    config.callbacks = config.plugins_config.build(before: nil, after: nil, ensure: nil)
    config.callbacks do
      before { calls << [:before, book_id, id] }
      after { calls << [:after, book_id, id] }
      self.ensure { calls << [:ensure, book_id, id] }
    end
    arguments = [position.id, "refresh_cached_balance", position.book_id]
    Accounting::BookAccountWorker.new.perform(*arguments)
    expect { Accounting::BookAccountWorker.new.perform(*arguments, "bad-date") }.to raise_error(Date::Error)
    expect(calls).to eq(%i[before after ensure before ensure].map { |event| [event, position.book_id, position.id] })
  ensure
    config.callbacks = original
  end

  it "refresh after commit uses serialized dates and book" do
    owner = create(:book)
    position = owner.book_accounts.create!(account: account("cash"))
    day = Date.new(2026, 1, 4)
    config = Accounting.config.models.book_account
    default_cache = config.balance_caching
    calls = []
    cache = ->(pos, calc, options) { calls << [pos, calc.call, options] }
    config.balance_caching(cache)

    Accounting::BookAccount.transaction do
      position.refresh_cached_balance_later(from: day)
      raise ActiveRecord::Rollback
    end
    expect(Accounting::BookAccountWorker.jobs).to be_empty
    owner.update!(period: {from: day, to: day.next_day})
    position.refresh_cached_balance_later
    owner.update!(period: {from: day.next_day, to: day + 2})
    job = Accounting::BookAccountWorker.jobs.fetch(0)
    expect(job["queue"]).to eq("accounting")
    expect(job["args"]).to eq([position.id, "refresh_cached_balance", owner.id, day.iso8601, day.next_day.iso8601])
    Accounting::BookAccountWorker.drain
    expect(calls).to eq([[position, 0, {from: day, to: day.next_day, force: true}]])
    other = create(:book, name: "Other").book_accounts.create!(account: account("cash"))
    worker = Accounting::BookAccountWorker.new
    worker.perform(position.id, "refresh_cached_balance", owner.id)
    worker.perform(position.id, "refresh_cached_balance", other.book_id)
    worker.perform(other.id, "refresh_cached_balance", other.book_id)
    expect(calls.map(&:first)).to eq([position, position, other])
  ensure
    config.balance_caching = default_cache
    Accounting::BookAccountWorker.clear
  end
end
