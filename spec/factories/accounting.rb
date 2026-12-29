# frozen_string_literal: true

FactoryBot.define do
  factory :book, class: "Accounting::Book" do
    name { "North" }
    currency { "MYR" }
  end

  factory :department do
    name { "North" }
  end

  factory :entry, class: "Accounting::Entry" do
    association :book, strategy: :create
    date { Date.current }

    transient do
      value { 10 }
      debit_account { Accounting::Account.find_by!(definition_key: "cash") }
      credit_account { Accounting::Account.find_by!(definition_key: "capital") }
    end

    after(:build) do |entry, attributes|
      entry.debit(attributes.debit_account, attributes.value)
      entry.credit(attributes.credit_account, attributes.value)
    end
  end
end
