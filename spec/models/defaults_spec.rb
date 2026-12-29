# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Default accounts" do
  it "classification and contra are independent" do
    expect(Accounting::Account.new(name: "Unclassified")).not_to be_valid
    expect(Accounting::Account).not_to respond_to(:normal_credit_balance)
    expect { Accounting::Account.new.balance_for(1, 0) }.to raise_error(NoMethodError, /normal_credit_balance/)
    %w[cash expense accounts_payable capital revenue].each do |key|
      record = account(key)
      credit = %w[accounts_payable capital revenue].include?(key)
      expect(record.class.normal_credit_balance).to eq(credit)
      expect(record).not_to be_contra
      expect(record.balance_for(10, 3)).to eq(credit ? -7 : 7)
      expect(record.increases_on_credit?).to eq(credit)
      contra = record.class.new(contra: true)
      expect(contra.normal_credit_balance).to eq(credit)
      expect(contra.balance_for(10, 3)).to eq(credit ? 7 : -7)
      expect(contra.increases_on_credit?).to eq(!credit)
    end
  end

  it "keeps the five accounting types independent of account names and host specializations" do
    expect(Accounting::Account.types).to eq([
      Accounting::Accounts::Asset, Accounting::Accounts::Equity, Accounting::Accounts::Expense,
      Accounting::Accounts::Liability, Accounting::Accounts::Revenue
    ])
    cash = account("cash")
    equipment = Accounting::Accounts::Asset.create!(name: "Equipment")
    expect(equipment.type).to eq(cash.type)
    equipment.update!(name: "Machinery")
    expect(equipment.reload.class.family).to equal(cash.class.family)
    expect(Accounting::Account.types).not_to include(Accounting::Machine)
  end

  it "rejects an independent family before registration or association generation" do
    expect do
      class Accounting::IndependentClearing < Accounting::Account
      end
    end.to raise_error(TypeError, /Inherit from Asset/)
    names = Accounting::Models::Decorators::Account::Object.registered_classes.map(&:name)
    expect(names).not_to include("Accounting::IndependentClearing")
    expect(Accounting::Book.reflect_on_association(:account_independent_clearings)).to be_nil
    expect(Accounting::AccountDefinition.new(definition_key: "unclassified", name: "Clearing",
      type: "Accounting::IndependentClearing")).not_to be_valid
    expect(Accounting::AccountDefinition.new(definition_key: "base", name: "Base",
      type: "Accounting::Account")).not_to be_valid
  ensure
    Accounting.send(:remove_const, :IndependentClearing) if Accounting.const_defined?(:IndependentClearing, false)
  end

  it "keeps normal direction and classification with the family even for nested subclasses" do
    expect(Accounting::Machine.family).to equal(Accounting::Accounts::Asset)
    expect(Accounting::Machine.category).to eq("asset")
    expect(Accounting::Machine).not_to respond_to(:normal_credit_balance=)
    expect(Accounting::Machine).not_to respond_to(:category=)
    expect(Accounting::AccountDefinition.new(definition_key: "machine", name: "Machine",
      type: "Accounting::Machine")).to be_valid
    registered = Accounting::Models::Decorators::Account::Object.registered_classes
    roots = registered.select { |klass| klass.superclass == Accounting::Account }
    expect(roots).to match_array(Accounting::Account.types)
  end

  it "account defaults" do
    expect(account("cash").name).to eq("Cash")
    expect(account("revenue").increases_on_credit?).to be(true)
    expect(Accounting.config.models.account.definitions_path).to eq(Rails.root.join("config/accounting/accounts.yml"))
    expect(Accounting.config.models.account.definitions_path).to exist
  end
end
