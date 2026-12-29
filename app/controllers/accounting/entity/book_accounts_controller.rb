# frozen_string_literal: true

module Accounting
  module Entity
    class BookAccountsController < ::Accounting::BookAccountsController
      include ::Accounting::Controllers::Concerns::CurrentEntity

      default_query_scope do |query|
        query.where(book: current_entity.accounting_books).where(book_id: params.fetch(:book_id))
      end
    end
  end
end
