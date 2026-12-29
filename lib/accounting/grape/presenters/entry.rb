# frozen_string_literal: true

module Accounting
  module Grape
    module Presenters
      class Entry < Base
        expose :id, :book_id, :date, :state, :posted_at, :description, :currency, :book_currency
        expose(:posted) { |entry| entry.posted? }
        expose :amounts do |entry|
          entry.recorded_amounts.map do |amount|
            presenter = amount.grape_api_resource_of(locals[:resource_context]).presenter.constantize
            presenter.represent(amount, root: false, locals: locals)
          end
        end
      end
    end
  end
end
