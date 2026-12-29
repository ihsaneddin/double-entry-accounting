# frozen_string_literal: true

module Accounting
  module Attributes
    class Reference < Metadata
      attribute :number, :string
      attribute :description, :string
    end
  end
end
