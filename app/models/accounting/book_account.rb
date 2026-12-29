# frozen_string_literal: true

module Accounting
  class BookAccount < ApplicationRecord
    self.table_name = "accounting_book_accounts"
    include ::Accounting::Models::Decorators::BookAccount::Object
  end
end
