# frozen_string_literal: true

module Accounting
  class Entry < ApplicationRecord
    self.table_name = "accounting_entries"
    include ::Accounting::Models::Decorators::Entry::Object

    accounting_attachable
  end
end
