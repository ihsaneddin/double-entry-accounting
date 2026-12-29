# frozen_string_literal: true

module Accounting
  class EntriesController < ApplicationController
    default_query_scope { |query| query.where(book_id: params.fetch(:book_id)) }

    fetch_resource_and_collection! do
      model_klass "Accounting::Entry"
      resource_var_name :entry
    end
  end
end
