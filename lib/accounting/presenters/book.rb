# frozen_string_literal: true

module Accounting
  module Presenters
    class Book
      include ::Alba::Resource

      attributes :id, :name, :code, :currency, :parent_id
    end
  end
end
