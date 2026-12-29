# frozen_string_literal: true

module Accounting
  class StatementsController < ApplicationController
    default_query_scope { |query| query.where(book_id: params.fetch(:book_id)) }

    fetch_resource_and_collection! do
      model_klass "Accounting::Statement"
      resource_var_name :statement
    end
  end
end
