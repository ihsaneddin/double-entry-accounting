# frozen_string_literal: true

module Accounting
  module Generators
    class ConfigGenerator < Rails::Generators::Base
      source_root File.join(__dir__, "templates")

      def generate_config
        copy_file "accounting.rb.tt", "config/initializers/accounting.rb"
        copy_file ::Accounting::Engine.root.join("config/accounts.yml").to_s, "config/accounting/accounts.yml"
      end
    end
  end
end
