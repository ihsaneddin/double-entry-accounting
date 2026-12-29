# frozen_string_literal: true

module Accounting
  module Grape
    module Presenters
      class BookAccount < Base
        expose :id, :book_id, :account_id
        expose(:code) { |position| position.account.code }
        expose(:period) { |position| {from: position.period.from, to: position.period.to} }
        expose(:name) { |position| position.account.name }
        expose(:category) { |position| position.account.category }
        expose(:contra) { |position| position.account.contra }
        expose(:normal_credit_balance) { |position| position.account.normal_credit_balance }
        expose(:normal_side) { |position| position.account.increases_on_credit? ? "credit" : "debit" }
        expose(:currency) { |position| position.book.currency }
        expose(:balance) { |position| position.period_balance }
      end
    end
  end
end
