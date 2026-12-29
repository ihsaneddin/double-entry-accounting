# frozen_string_literal: true

module Accounting
  module Accounts
    class Expense < ::Accounting::Account
      def self.normal_credit_balance
        false
      end
    end
  end
end
