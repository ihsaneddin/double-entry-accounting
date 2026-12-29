# frozen_string_literal: true

module Accounting
  module Models::Extensions::Amounts::OnBooks
    def in_journal_order(**range)
      lines = super
      currency = proxy_association.owner.currency
      if lines.joins(entry: :book).where.not(accounting_books: {currency: currency}).exists?
        raise ArgumentError, "Select books in a single currency"
      end

      lines
    end

    private

    def sum_book_amounts(rows, keys)
      # Check the actual selection, including its period, joins and limit.
      selected = klass.base_class.from(rows, klass.table_name)
      currency = proxy_association.owner.currency
      if selected.joins(entry: :book).where.not(accounting_books: {currency: currency}).exists?
        raise ArgumentError, "Select books in a single currency"
      end

      super
    end
  end
end
