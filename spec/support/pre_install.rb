# frozen_string_literal: true

# The engine must be able to boot while the install task is still pending.
require "accounting"
require "action_controller/railtie"
require "action_view/railtie"
require "rails/generators"

root = Pathname(ENV.fetch("ACCOUNTING_TEST_SOCKET"))
ENV["DATABASE_URL"] = "postgresql:///postgres?host=#{root}"

class InstallerHost < Rails::Application
  config.load_defaults 7.0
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

# Exercise the upgrade on legacy evidence before installing the new schema.
Rails::Generators.invoke("accounting:attachment_targets", options, destination_root: root)
require root.glob("db/migrate/*_add_targets_to_accounting_attachments.rb").fetch(0).to_s
connection = ActiveRecord::Base.connection
key_type = options.empty? ? :bigint : :uuid
ActiveRecord::Migration.verbose = false
connection.transaction do
  connection.create_table(:accounting_attachments, id: key_type) do |t|
    t.references :owner, polymorphic: true, null: false, type: key_type
  end
  owner_id = options.empty? ? 1 : SecureRandom.uuid
  connection.execute("INSERT INTO accounting_attachments (owner_type, owner_id) VALUES ('Entry', #{connection.quote(owner_id)})")
  AddTargetsToAccountingAttachments.migrate(:up)
  old = connection.select_one("SELECT * FROM accounting_attachments")
  raise "Existing evidence changed" unless old["owner_id"] == owner_id && old.fetch("target_id").nil? && old.fetch("target_type").nil?
  raise "Wrong target key type" unless connection.columns(:accounting_attachments).find { |c| c.name == "target_id" }.sql_type == key_type.to_s

  AddTargetsToAccountingAttachments.migrate(:down)
  raise "Rollback lost evidence" unless connection.select_value("SELECT owner_id FROM accounting_attachments") == owner_id
  raise ActiveRecord::Rollback
end
