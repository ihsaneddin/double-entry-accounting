# frozen_string_literal: true

module Accounting
  module Reference
    class EntriesController < ::Accounting::EntriesController
      include ::Accounting::Controllers::Concerns::CurrentReference

      default_query_scope do |query|
        query.merge(current_reference.public_send(model_class_constant.entry_relation_name_on_accounting_reference))
      end
    end
  end
end
