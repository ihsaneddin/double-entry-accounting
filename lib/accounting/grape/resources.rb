# frozen_string_literal: true

module Accounting
  module Grape
    module Resources
      autoload :Base, "accounting/grape/resources/base"
      autoload :Entries, "accounting/grape/resources/entries"
      autoload :BookAccounts, "accounting/grape/resources/book_accounts"
      autoload :Books, "accounting/grape/resources/books"
      autoload :Amounts, "accounting/grape/resources/amounts"
      autoload :Attachments, "accounting/grape/resources/attachments"
      autoload :Statements, "accounting/grape/resources/statements"
    end
  end
end
