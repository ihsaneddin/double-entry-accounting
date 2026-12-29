# frozen_string_literal: true

RSpec.configure do |config|
  config.disable_monkey_patching!
  config.expect_with(:rspec) { |expectations| expectations.syntax = :expect }
  config.order = :random
  config.filter_run_excluding reload: true unless ENV["ACCOUNTING_TEST_RELOAD"]
  config.filter_run_excluding redis: true unless ENV["ACCOUNTING_TEST_REDIS"]
end
