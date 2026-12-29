# frozen_string_literal: true

module Accounting
  module Presenters
    class BookAccount
      include ::Alba::Resource

      attributes :id, :book_id, :account_id
      attribute(:code) { |position| position.account.code }
      attribute(:period) { |position| {from: position.period.from, to: position.period.to} }
      attribute(:name) { |position| position.account.name }
      attribute(:category) { |position| position.account.category }
      attribute(:contra) { |position| position.account.contra }
      attribute(:normal_credit_balance) { |position| position.account.normal_credit_balance }
      attribute(:normal_side) { |position| position.account.increases_on_credit? ? "credit" : "debit" }
      attribute(:currency) { |position| position.book.currency }
      attribute(:balance) { |position| position.period_balance }
    end
  end
end
