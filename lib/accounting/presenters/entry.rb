# frozen_string_literal: true

module Accounting
  module Presenters
    class Entry
      include ::Alba::Resource

      attributes :id, :book_id, :date, :state, :posted_at, :description, :currency, :book_currency
      attribute(:posted) { |entry| entry.posted? }
      attribute :amounts do |entry|
        entry.recorded_amounts.map do |amount|
          presenter = amount.api_resource_of(params[:resource_context]).presenter.constantize
          presenter.new(amount, params: params).serializable_hash
        end
      end
    end
  end
end
