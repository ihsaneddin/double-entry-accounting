# frozen_string_literal: true

module Accounting
  module Models::Extensions::Amounts
    def total(from: proxy_association.owner.period.from, to: proxy_association.owner.period.to)
      # Keep each occurrence once per selected group, including groups from a join.
      rows = during(from: from, to: to).except(:group, :having)
      keys = group_values.each_index.map { |i| "group_#{i}" }
      fields = arel_columns(group_values).zip(keys).map { |column, key| column.as(key) }
      rows = if limit_value || offset_value
               rows.reselect(klass.arel_table[Arel.star], *fields)
             else
               rows.except(:order).reselect(:id, :entry_id, :book_amount, *fields)
             end
      sum_book_amounts(rows.distinct, keys)
    end

    def net_movement(normal_side:, from: proxy_association.owner.period.from, to: proxy_association.owner.period.to)
      totals = posted.group(:side).total(from: from, to: to)
      signed_total(totals["debit"].to_d, totals["credit"].to_d, normal_side)
    end

    def movement_totals(normal_side:, from: proxy_association.owner.period.from, to: proxy_association.owner.period.to)
      raise ArgumentError, "Select amounts before pagination" if limit_value || offset_value
      raise ArgumentError, "Invalid date range" if from && to && from > to

      # One grouped read keeps the amount brought forward and the period on the same revision.
      earlier = from ? ::Accounting::Entry.arel_table[:date].lt(from) : Arel.sql("FALSE")
      totals = posted.group(:side, earlier).total(from: nil, to: to)
      opening = signed_total(totals[["debit", true]].to_d, totals[["credit", true]].to_d, normal_side)
      debit = totals[["debit", false]].to_d
      credit = totals[["credit", false]].to_d
      {opening_balance: opening, total_debit: debit, total_credit: credit,
       balance: opening + signed_total(debit, credit, normal_side)}
    end

    # Calculate in journal order before the caller searches, sorts or pages the result.
    # A lower date bound hides earlier rows without losing their contribution.
    def with_running_balance(normal_side:, from: proxy_association.owner.period.from, to: proxy_association.owner.period.to,
                             opening: nil)
      raise ArgumentError, "Select amounts before pagination" if limit_value || offset_value
      raise ArgumentError, "Invalid date range" if from && to && from > to
      raise ArgumentError, "Expected a debit or credit normal side" unless %w[debit credit].include?(normal_side.to_s)

      lines = in_journal_order(from: opening.nil? ? nil : from, to: to)
      projection = klass.sanitize_sql_array([<<~SQL, opening || 0, normal_side.to_s])
        accounting_amounts.*, accounting_entries.date AS journal_date,
        ? + SUM(CASE WHEN accounting_amounts.side = ? THEN accounting_amounts.book_amount
                     ELSE -accounting_amounts.book_amount END)
            OVER (ORDER BY accounting_entries.date, accounting_amounts.entry_id, accounting_amounts.id
                  ROWS UNBOUNDED PRECEDING) AS running_balance
      SQL
      result = klass.from(lines.except(:order, :preload).select(Arel.sql(projection)), klass.table_name)
      result = result.where(journal_date: from..) if from
      result.preload(:entry).order(:journal_date, :entry_id, :id).readonly
    end

    def each_with_balance(**options)
      return enum_for(__method__, **options) unless block_given?

      with_running_balance(**options).each { |line| yield line, line.running_balance }
    end

    def in_journal_order(from:, to:)
      selection = posted.during(from: from, to: to)
      selection = selection.except(:order) unless limit_value || offset_value
      # A join can return an occurrence more than once. Re-read by identity in journal order.
      lines = klass.where(id: selection.reselect(:id)).joins(:entry).preload(:entry)
      lines.order("accounting_entries.date", :entry_id, :id)
    end

    private

    def signed_total(debit, credit, normal_side)
      case normal_side.to_s
      when "debit" then debit - credit
      when "credit" then credit - debit
      else raise ArgumentError, "Expected a debit or credit normal side"
      end
    end

    def sum_book_amounts(rows, keys)
      only(:having).from(rows, klass.table_name).group(keys).sum(:book_amount)
    end
  end
end
