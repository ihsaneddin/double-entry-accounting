# frozen_string_literal: true

module Accounting
  module Attributes
    class Entry < Metadata
      attribute :posted_at, :datetime
      attribute :reference_metadata
    end
  end
end
