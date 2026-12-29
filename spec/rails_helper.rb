# frozen_string_literal: true

ENV["RAILS_ENV"] = "test"
require_relative "spec_helper"
# RSpec adds the checkout's lib to the load path ahead of the installed gem.
if ENV["ACCOUNTING_PACKAGE"]
  source = File.expand_path("../lib", __dir__)
  $LOAD_PATH.delete_if { |path| File.expand_path(path) == source }
end
require_relative "support/postgres"
require_relative "support/host"
require "rspec/rails"
require "database_cleaner/active_record"

module AccountingHelpers
  def account(key)
    Accounting::Account.find_by!(definition_key: key)
  end
end

RSpec.configure do |config|
  config.include FactoryBot::Syntax::Methods
  config.include AccountingHelpers
  config.use_transactional_fixtures = false
  config.filter_rails_from_backtrace!

  # Publication, cache invalidation and concurrent writes require real commits.
  config.before(:suite) do
    DatabaseCleaner[:active_record].strategy = :truncation
  end

  config.before do
    Rails.cache.clear
    Accounting::Account.instance_exec(&Accounting.config.models.account.default_accounts_builder)
  end

  config.after { DatabaseCleaner[:active_record].clean }
end
