# frozen_string_literal: true

module Accounting
  module Subscribers
    require "accounting/subscribers/book_subscriber"
    require "accounting/subscribers/entry_subscriber"
    require "accounting/subscribers/amount_subscriber"
    require "accounting/subscribers/book_account_subscriber"
    require "accounting/subscribers/statement_subscriber"
    require "accounting/subscribers/attachment_subscriber"
  end
end
