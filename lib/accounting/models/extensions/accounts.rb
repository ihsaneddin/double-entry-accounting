# frozen_string_literal: true

module Accounting
  module Models::Extensions::Accounts
    def balance(**range)
      positions = proxy_association.owner.public_send(proxy_association.reflection.options.fetch(:through))
      selected = klass.unscoped.from(self, klass.table_name).select(:id)
      positions.where(account_id: selected).sum_balances(**range) do |position, value|
        position.account.contribution_to_category(value)
      end
    end
  end
end
