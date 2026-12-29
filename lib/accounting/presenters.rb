# frozen_string_literal: true

module Accounting
  module Presenters
    autoload :Amount, "accounting/presenters/amount"
    autoload :Entry, "accounting/presenters/entry"
    autoload :BookAccount, "accounting/presenters/book_account"
    autoload :Book, "accounting/presenters/book"
    autoload :Attachment, "accounting/presenters/attachment"
    autoload :Statement, "accounting/presenters/statement"
  end
end
