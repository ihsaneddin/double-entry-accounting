# frozen_string_literal: true

module Accounting
  module Models::Extensions::Amounts::BookAccounts
    def balances(from: proxy_association.owner.period.from, to: proxy_association.owner.period.to)
      positions = distinct(false).preload(:account).to_a
      amounts = ::Accounting::Amount.posted.where(book_account: positions)
      totals = amounts.extending(*amounts.klass.amount_relation_extensions)
                      .group(:book_account_id, :side).total(from: from, to: to)
      positions.index_with do |position|
        position.account.balance_for(totals[[position.id, "debit"]], totals[[position.id, "credit"]])
      end
    end

    def sum_balances(**range)
      currency = proxy_association.owner.currency
      includes(:book).balances(**range).sum(BigDecimal("0")) do |position, value|
        raise ArgumentError, "Select books in a single currency" if position.book.currency != currency

        yield position, value
      end
    end

    def trial_balance(**range)
      positions = distinct(false).reselect(:id)
      lines = proxy_association.owner.subtree_amounts.where(book_account_id: positions)
      totals = lines.posted.group(:side).total(**range)
      totals["debit"].to_d - totals["credit"].to_d
    end
  end
end
