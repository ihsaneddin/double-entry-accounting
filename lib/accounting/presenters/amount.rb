# frozen_string_literal: true

module Accounting
  module Presenters
    class Amount
      include ::Alba::Resource

      attributes :id, :book_account_id, :account_id, :side, :currency, :book_currency
      attribute(:running_balance, if: proc { |line| line.has_attribute?(:running_balance) }) do |line|
        line.running_balance.to_s("F")
      end
      attribute(:account) { |line| line.account&.name }
      attribute(:code) { |line| line.account&.code }
      attribute(:amount) { |line| line.amount&.to_s("F") }
      attribute(:book_amount) { |line| line.book_amount&.to_s("F") }
    end
  end
end
