# frozen_string_literal: true

module Accounting
  module Consumer
    class StatementsController < ::Accounting::StatementsController
      include ::Accounting::Controllers::Concerns::CurrentConsumer

      default_query_scope do |query|
        members = current_consumer.public_send(model_class_constant.statement_relation_name_on_accounting_statement_consumer)
        query.where(id: members.select(:id))
      end
    end
  end
end
