# frozen_string_literal: true

module Accounting
  module Attributes
    class Entry < Metadata
      attribute :posted_at, :datetime
      attribute :reference_metadata, ::Accounting.config.models.reference.metadata_base_class_constant.to_type
      validates :reference_metadata, store_model: true, allow_nil: true
    end
  end
end
