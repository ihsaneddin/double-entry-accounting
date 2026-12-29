# frozen_string_literal: true

module Accounting
  module Models::Decorators::Amount::Debit
    module ClassMethods
      def debit
        raise ArgumentError, "An amount cannot have two fixed sides" if credit?
        return if debit?

        attribute :side, :string, default: "debit"
        validates :side, inclusion: {in: ["debit"]}
        define_inheritable_singleton_method(:debit?) { true }
      end
    end

    extend ::Accounting::Models::Decorators::Amount::Object
  end
end
