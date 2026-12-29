# frozen_string_literal: true

# Host records supply the identity of a purchase and the application of a receipt.
# Neither the buyer nor a statement owns an accounting Account.
class TradeCustomer < ActiveRecord::Base
  self.table_name = "departments"
  has_many :purchases, class_name: "TradePurchase", foreign_key: :buyer_id

  # The host attributes the movement when it is recorded. An order may later
  # be transferred and a correction may have a different causal reference.
  def trade_entries(book)
    book.entry_trade_entries.where("accounting_entries.metadata -> 'application' ->> 'buyer_id' = ?", id.to_s)
  end

  # The picker and direct generation start with the same commercial population.
  def charged_purchases(book, through: nil)
    due = Accounting::Account.where(definition_key: "accounts_receivable")
    debits = book.amounts.where(side: :debit, book_account: book.book_accounts.where(account: due))
    charges = trade_entries(book).posted.where(reference_type: TradePurchase.polymorphic_name,
                                             id: debits.select(:entry_id))
    charges = charges.where(date: ..through) if through
    charges = charges.where("reference_id::text = accounting_entries.metadata -> 'application' ->> 'purchase_id'")
    purchases.where(id: charges.select(:reference_id))
  end

  def trade_amounts(book, purchase_ids: nil)
    entries = trade_entries(book)
    if purchase_ids
      entries = entries.where("accounting_entries.metadata -> 'application' ->> 'purchase_id' IN (?)", purchase_ids.map(&:to_s))
    end
    # Releasing an advance and applying it cancel in the party history.
    # Only the receivable side reduces an order's outstanding amount.
    keys = purchase_ids ? %w[accounts_receivable] : %w[accounts_receivable accounts_payable]
    accounts = Accounting::Account.where(definition_key: keys)
    book.amounts.where(entry: entries, book_account: book.book_accounts.where(account: accounts))
  end

  accounting_statement_consumer do
    metadata { {name: name} }
  end
end

class TradePurchase < ActiveRecord::Base
  belongs_to :buyer, class_name: "TradeCustomer"
  has_many :receipts, class_name: "TradeReceipt", foreign_key: :purchase_id
  accounting_reference metadata: proc { {number: number, purchase_id: id, buyer_id: buyer_id} }
end

class TradeReceipt < ActiveRecord::Base
  belongs_to :purchase, class_name: "TradePurchase"
  accounting_reference metadata: proc { {number: number, purchase_id: purchase_id, buyer_id: purchase.buyer_id} }
end

module Accounting
  class TradeEntry < Entry
    module TradeDetails
      extend ActiveSupport::Concern

      included do
        attribute :application
      end
    end

    define_metadata_class patch_store_model_class!(
      base: store_model_klass_of(:metadata), mod: TradeDetails, name: :TradeMetadata
    )

    before_validation on: :create do
      self.application ||= reference_metadata&.deep_dup
    end
    validates :application, presence: true
    validate on: :update do
      errors.add(:application, :fixed) if application != metadata_in_database.application
    end

    def build_reversal(...)
      super.tap { |opposite| opposite.application = metadata_in_database.application.deep_dup }
    end
  end

  class CustomerHistory < Statement
    validates :consumer, presence: true

    movement_statement do
      normal_side "credit"
      amounts { consumer.trade_amounts(book) }
      details do |line|
        source = line.entry.application
        {reference: source.fetch("number"), purchase_id: source.fetch("purchase_id")}
      end
    end
  end

  class SelectedPurchases < CustomerHistory
    def purchase_ids
      data&.dig("selection", "purchase_ids")
    end

    validates :purchase_ids, presence: true, on: :create
    validate on: :create do
      next if purchase_ids.blank? || !consumer || !book

      eligible = consumer.charged_purchases(book, through: data["to"]).where(id: purchase_ids)
      errors.add(:purchase_ids, :invalid) unless eligible.pluck(:id).map(&:to_s).sort == purchase_ids
    end

    movement_statement do
      normal_side "debit"
      selection do |params|
        {purchase_ids: Array(params[:purchase_ids]).map(&:to_s).uniq.sort}
      end
      amounts do |selection|
        consumer.trade_amounts(book, purchase_ids: selection.fetch(:purchase_ids))
      end
      details do |line|
        source = line.entry.application
        {reference: source.fetch("number"), purchase_id: source.fetch("purchase_id")}
      end
    end
  end
end

FactoryBot.define do
  factory :trade_entry, parent: :entry, class: "Accounting::TradeEntry"
end
