# frozen_string_literal: true

module Accounting
  class AccountDefinition
    include ActiveModel::Model
    include ActiveModel::Attributes

    attribute :definition_key, :string
    attribute :name, :string
    attribute :code, :string
    attribute :type, :string
    attribute :contra, :boolean, default: false
    attribute :metadata, default: -> { {} }

    validates :definition_key, :name, presence: true
    validates :contra, inclusion: {in: [true, false]}
    validate do
      errors.add(:type, :invalid) unless account_class&.classified?
    end

    def account_class
      ::Accounting::Models::Decorators::Account::Object.registered_classes.find { |klass| klass.sti_name == type }
    end

    def self.load(path)
      YAML.safe_load(File.read(path)).fetch("accounts").map do |key, attributes|
        new(attributes.merge("definition_key" => key)).tap(&:validate!)
      end
    end
  end
end
