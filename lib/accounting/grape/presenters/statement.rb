# frozen_string_literal: true

module Accounting
  module Grape
    module Presenters
      class Statement < Base
        expose :id, :book_id, :consumer_type, :consumer_id, :number, :created_at, :data
      end
    end
  end
end
