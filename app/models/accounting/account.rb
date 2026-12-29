# frozen_string_literal: true

module Accounting
  class Account < ApplicationRecord
    self.table_name = "accounting_accounts"
    include ::Accounting::Models::Decorators::Account::Object
  end
end
