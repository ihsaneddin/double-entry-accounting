# frozen_string_literal: true

module Accounting
  module Accounts
    class Liability < ::Accounting::Account
      def self.normal_credit_balance
        true
      end
    end
  end
end
