# frozen_string_literal: true

module Accounting
  module Grape
    module Presenters
      class Book < Base
        expose :id, :name, :code, :currency, :parent_id
      end
    end
  end
end
