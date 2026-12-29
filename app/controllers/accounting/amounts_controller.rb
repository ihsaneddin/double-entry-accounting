# frozen_string_literal: true

module Accounting
  class AmountsController < ApplicationController
    include ::Accounting::Controllers::Concerns::CurrentAmountReference

    default_query_scope do |query|
      query.merge(current_amount_reference.public_send(model_class_constant.amount_relation_name_on_accounting_amount_reference))
    end

    fetch_resource_and_collection! do
      model_klass "Accounting::Amount"
      resource_var_name :amount
    end
  end
end
