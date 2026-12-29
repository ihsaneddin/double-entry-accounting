# frozen_string_literal: true

module Accounting
  module Models::Decorators::Amount::Credit
    module ClassMethods
      def credit
        raise ArgumentError, "An amount cannot have two fixed sides" if debit?
        return if credit?

        attribute :side, :string, default: "credit"
        validates :side, inclusion: {in: ["credit"]}
        define_inheritable_singleton_method(:credit?) { true }
      end
    end

    extend ::Accounting::Models::Decorators::Amount::Object
  end
end
