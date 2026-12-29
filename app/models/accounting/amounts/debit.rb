# frozen_string_literal: true

module Accounting
  module Amounts
    class Debit < Amount
      debit

      # The side also includes host amounts with an independent STI type.
      def self.amount_collection_class
        self == Debit ? base_class : super
      end

      def self.amount_collection_filters
        {side: "debit"}
      end

      def self.amount_relation_name_on_entry
        self == Debit ? :debit_amounts : super
      end

      def self.amount_relation_name_on_book
        self == Debit ? :debit_amounts : super
      end

      def self.amount_relation_name_on_book_account
        self == Debit ? :debit_amounts : super
      end
    end
  end
end
