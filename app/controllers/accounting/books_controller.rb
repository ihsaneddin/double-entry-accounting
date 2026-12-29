# frozen_string_literal: true

module Accounting
  class BooksController < ApplicationController
    include ::Accounting::Controllers::Concerns::CurrentEntity

    default_query_scope do |query|
      query.merge(current_entity.public_send(model_class_constant.book_relation_name_on_accounting_entity))
    end

    fetch_resource_and_collection! do
      model_klass "Accounting::Book"
      resource_var_name :book
    end
  end
end
