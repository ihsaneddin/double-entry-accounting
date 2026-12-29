# frozen_string_literal: true

module Accounting
  class BookAccountsController < ApplicationController
    default_query_scope { |query| query.where(book_id: params.fetch(:book_id)) }

    fetch_resource_and_collection! do
      model_klass "Accounting::BookAccount"
      resource_var_name :book_account
    end
  end
end
