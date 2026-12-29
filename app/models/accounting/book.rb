# frozen_string_literal: true

module Accounting
  class Book < ApplicationRecord
    self.table_name = "accounting_books"
    include ::Accounting::Models::Decorators::Book::Object
  end
end
