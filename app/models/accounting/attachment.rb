# frozen_string_literal: true

module Accounting
  class Attachment < ApplicationRecord
    self.table_name = "accounting_attachments"
    include ::Accounting::Models::Decorators::Attachment::Object
  end
end
