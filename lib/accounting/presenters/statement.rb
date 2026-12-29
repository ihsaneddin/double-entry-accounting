# frozen_string_literal: true

module Accounting
  module Presenters
    class Statement
      include ::Alba::Resource

      attributes :id, :book_id, :consumer_type, :consumer_id, :number, :created_at, :data
    end
  end
end
