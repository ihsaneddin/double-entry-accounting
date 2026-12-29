# frozen_string_literal: true

module Accounting
  module Attributes
    class Book < Metadata
      class Period < Metadata
        attribute :from, :date
        attribute :to, :date

        validate do
          errors.add(:to, :invalid) if from && to && to < from
        end
      end

      class Closing < Metadata
        attribute :from, :date
        attribute :through, :date

        validates :through, presence: true
        validate do
          errors.add(:from, :invalid) if from && through && from > through
        end

        def range
          from..through
        end

        def covers?(date)
          date && through && range.cover?(date)
        end
      end

      attribute :period, Period.to_type, default: -> { Period.new }
      validates :period, store_model: true
      validate { errors.add(:period, :blank) if period.nil? }
      attribute :closings, Closing.to_array_type, default: -> { [] }
      validates :closings, store_model: true
      validate { errors.add(:closings, :blank) if closings.nil? }
    end
  end
end
