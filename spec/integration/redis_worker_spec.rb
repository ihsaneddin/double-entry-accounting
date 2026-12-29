# frozen_string_literal: true

require "rails_helper"

require "timeout"

# Run in its own process because embedding Sidekiq freezes its configuration.
RSpec.describe "Sidekiq integration", :redis do
  it "committed balance refresh on the registered queue" do
    directory = ENV.fetch("ACCOUNTING_TEST_SOCKET")
    socket = File.join(directory, "redis.sock")
    ENV["REDIS_URL"] = "unix://#{socket}"
    pid = Process.spawn("redis-server", "--port", "0", "--dir", directory, "--unixsocket", socket,
                        "--save", "", "--appendonly", "no", out: File::NULL)
    Timeout.timeout(5) { sleep 0.02 until File.socket?(socket) }
    server = Sidekiq.configure_embed do |config|
      config.redis = {url: ENV.fetch("REDIS_URL")}
      config[:timeout] = 3
      config.concurrency = 1
      config.queues = ["default"]
      config.logger.level = Logger::ERROR
    end
    results = Queue.new
    Accounting.config.models.book_account.balance_caching do |position, calculate, options|
      results << [position.id, calculate.call, options]
    end
    owner = create(:book)
    entry = owner.entry_reviewed_entries.build
    entry.debit(account("cash"), 9)
    entry.save!
    expect(entry.verify).to be(false)
    position = owner.book_accounts.find_by!(account: account("cash"))

    server.run
    [[nil, 0], [:verify!, 9], [:reopen!, 0]].each do |event, expected|
      entry.credit(account("capital"), 9) if event == :verify!
      entry.public_send(event) if event
      position.refresh_cached_balance_later(from: entry.date)
      result = Timeout.timeout(10) { results.pop }
      expect(result).to eq([position.id, expected, {from: entry.date, to: nil, force: true}])
    end
  ensure
    begin
      server&.stop
    ensure
      if pid
        Process.kill("TERM", pid)
        Process.wait(pid)
      end
    end
  end
end
