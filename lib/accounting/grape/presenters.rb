# frozen_string_literal: true

module Accounting
  module Grape
    module Presenters
      autoload :Base, "accounting/grape/presenters/base"
      autoload :Amount, "accounting/grape/presenters/amount"
      autoload :Entry, "accounting/grape/presenters/entry"
      autoload :BookAccount, "accounting/grape/presenters/book_account"
      autoload :Book, "accounting/grape/presenters/book"
      autoload :Attachment, "accounting/grape/presenters/attachment"
      autoload :Statement, "accounting/grape/presenters/statement"
    end
  end
end
