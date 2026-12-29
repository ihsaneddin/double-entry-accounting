# frozen_string_literal: true

module Accounting
  module Grape
    module Presenters
      class Amount < Base
        expose :id, :book_account_id, :account_id, :side, :currency, :book_currency
        expose(:running_balance, if: ->(line, _) { line.has_attribute?(:running_balance) }) do |line|
          line.running_balance.to_s("F")
        end
        expose(:account) { |line| line.account&.name }
        expose(:code) { |line| line.account&.code }
        expose(:amount) { |line| line.amount&.to_s("F") }
        expose(:book_amount) { |line| line.book_amount&.to_s("F") }
      end
    end
  end
end
