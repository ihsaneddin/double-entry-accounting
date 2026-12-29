# frozen_string_literal: true

module Accounting
  module Amounts
    class Credit < Amount
      credit

      # The side also includes host amounts with an independent STI type.
      def self.amount_collection_class
        self == Credit ? base_class : super
      end

      def self.amount_collection_filters
        {side: "credit"}
      end

      def self.amount_relation_name_on_entry
        self == Credit ? :credit_amounts : super
      end

      def self.amount_relation_name_on_book
        self == Credit ? :credit_amounts : super
      end

      def self.amount_relation_name_on_book_account
        self == Credit ? :credit_amounts : super
      end
    end
  end
end
