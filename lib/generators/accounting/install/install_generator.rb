# frozen_string_literal: true

require "rails/generators/active_record"

module Accounting
  module Generators
    class InstallGenerator < ::Rails::Generators::Base
      include ActiveRecord::Generators::Migration
      source_root File.join(__dir__, "templates")

      class_option :uuid, type: :boolean, default: false

      def copy_migration
        migration_template "migration.rb", "db/migrate/create_accounting_tables.rb"
      end
    end
  end
end
