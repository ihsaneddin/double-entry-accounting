# frozen_string_literal: true

# The engine must be able to boot while the install task is still pending.
require "accounting"
require "action_controller/railtie"
require "action_view/railtie"
require "rails/generators"

root = Pathname(ENV.fetch("ACCOUNTING_TEST_SOCKET"))
ENV["DATABASE_URL"] = "postgresql:///postgres?host=#{root}"

class InstallerHost < Rails::Application
  config.load_defaults 8.0
  config.cache_classes = true
  config.eager_load = false
  config.logger = Logger.new(File::NULL)
  config.secret_key_base = SecureRandom.hex(64)
end

InstallerHost.config.root = root
InstallerHost.initialize!
raise "Unexpected account data" if Accounting::Account.table_exists?

options = ENV["ACCOUNTING_UUID"] == "1" ? ["--uuid"] : []
Rails::Generators.invoke("accounting:install", options, destination_root: root)
Rails::Generators.invoke("accounting:config", [], destination_root: root)
raise "Missing initializer" unless root.join("config/initializers/accounting.rb").file?
