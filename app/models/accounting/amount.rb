# frozen_string_literal: true

module Accounting
  class Amount < ApplicationRecord
    self.table_name = "accounting_amounts"
    include ::Accounting::Models::Decorators::Amount::Object

    accounting_attachable
  end
end
