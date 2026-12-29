# frozen_string_literal: true

module Accounting
  class Statement < ApplicationRecord
    self.table_name = "accounting_statements"
    include ::Accounting::Models::Decorators::Statement::Object
  end
end
