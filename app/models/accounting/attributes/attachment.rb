# frozen_string_literal: true

module Accounting
  module Attributes
    class Attachment < Metadata
      attribute :owner_metadata
      attribute :target_metadata
    end
  end
end
