# frozen_string_literal: true

module Accounting
  module Attributes
    class Metadata
      include StoreModel::Model

      # StoreModel serializes extra keys but compares only declared attributes.
      # Active Record uses this comparison to decide whether to persist changes.
      def ==(other)
        super && unknown_attributes.as_json == other.unknown_attributes.as_json
      end
      alias eql? ==

      def hash
        [super, unknown_attributes.as_json].hash
      end

      def blank?
        super && unknown_attributes.empty?
      end
    end
  end
end
