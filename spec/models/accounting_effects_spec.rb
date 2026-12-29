# frozen_string_literal: true

require "rails_helper"

class TravelClaim < ExpenseClaim
end

class PurchaseRequest < ActiveRecord::Base
  self.table_name = "departments"
  attr_accessor :book

  def quoted_price(order, price:)
    price if order == self
  end

  accounting_reference do
    builders do
      entry { |attributes| accounting_entry_vouchers.build(attributes) }
    end
    defaults do
      entry do
        book :book
      end
    end
    entries do
      purchase do
        amounts do
          equipment do
            account { Accounting::Account.find_by!(definition_key: "expense") }
            debit { |request| request.fetch(:price) }
          end
          bank do
            account { Accounting::Account.find_by!(definition_key: "cash") }
            credit { |request| request.fetch(:price) }
          end
        end
      end
      confirmed_purchase do
        attributes { |order, price:| {description: order.name} }
        amounts do
          equipment do
            account { Accounting::Account.find_by!(definition_key: "expense") }
            debit { |order, price:| price }
          end
          bank do
            account { Accounting::Account.find_by!(definition_key: "cash") }
            credit PurchaseRequest.instance_method(:quoted_price)
          end
        end
      end
    end
    effects do
      confirm do
        entry :confirmed_purchase
        action :create
        condition { |order, price:| order.persisted? && price.positive? }
        amounts %i[equipment bank]
        event :approve
      end
      prepare do
        entry :purchase
        action :create
      end
      authorize do
        entry :purchase
        amounts %i[equipment bank]
        event :approve
      end
    end
  end
end

RSpec.describe "Reference effects" do
  let(:book) { create(:book) }
  let(:claim) { ExpenseClaim.create!(book: book, travel: 40, lodging: 40) }
  let(:movement) { claim.accounting_entry_for(:reimbursement) }

  it "passes the order and named price through conditions, attributes and both sides" do
    request = PurchaseRequest.create!(book: book, name: "Equipment")
    expect(request.apply_accounting_confirm(request, price: 0)).to be(false)
    purchase = request.apply_accounting_confirm(request, price: 12)
    expect(purchase.description).to eq(request.name)
    expect(purchase.reload.amounts.map(&:amount)).to eq([12, 12])
    expect(purchase).to be_posted
  end

  it "selects a host voucher through the configured builder and uses its own approval event and posted states" do
    request = PurchaseRequest.create!(book: book)
    draft = request.apply_accounting_prepare
    expect(draft).to be_a(Accounting::Voucher)
    expect(draft).to be_draft
    expect(draft.amounts).to be_empty
    approved = request.apply_accounting_authorize(price: 50)
    expect(approved.id).to eq(draft.id)
    expect(approved.state).to eq("A")
    expect(approved).to be_posted
    expect(book.account_expenses.balance).to eq(50)
  end

  it "inherits the participant configuration without applying an inherited event twice" do
    child = TravelClaim.create!(book: book, travel: 5, lodging: 0)
    ClaimDecision.create!(claim: child, name: "approved")
    expect(child.accounting_entries.sole).to be_posted
  end

  it "distinguishes equal amounts on one account and preserves evidence on the surviving occurrence" do
    original = movement.id
    travel = movement.amounts.find_by!(composition_key: "travel")
    lodging = movement.amounts.find_by!(composition_key: "lodging")
    expect(travel.book_account).to eq(lodging.book_account)
    receipt = lodging.accounting_attachments.create!
    claim.travel = 0
    claim.lodging = 70
    revised = claim.apply_accounting_revise(reason: "Hotel only")
    expect(revised.id).to eq(original)
    expect(revised.description).to eq("Hotel only")
    expect(revised.amounts.ids).not_to include(travel.id)
    expect(lodging.reload.amount).to eq(70)
    expect(lodging.accounting_attachments).to contain_exactly(receipt)
    expect(revised.amounts.find_by!(composition_key: "payable").amount).to eq(70)
    expect(revised).not_to be_posted
    ClaimDecision.create!(claim: claim, name: "review")
    expect(movement.reload).not_to be_posted
    ClaimDecision.create!(claim: claim, name: "approved")
    expect(movement.reload).to be_posted
    expect(lodging.book_account.balance).to eq(70)
  end

  it "preserves lines outside the definition and keeps the same named movement on another reference independent" do
    other = ExpenseClaim.create!(book: book, travel: 12, lodging: 13)
    extra = movement.debit(account("cash"), 3)
    offset = movement.credit(account("capital"), 3, composition_key: "adjustment")
    movement.save!
    claim.travel = 15
    claim.apply_accounting_revise(reason: "Correct fare")
    expect(movement.reload.amounts.ids).to include(extra.id, offset.id)
    claim.apply_accounting_withdraw
    expect(Accounting::Entry.exists?(movement.id)).to be(false)
    expect(other.accounting_entry_for(:reimbursement).amounts.length).to eq(3)
    expect { claim.apply_accounting_approve }.to raise_error(ActiveRecord::RecordNotFound)
  end

  it "honors claim approval on direct, nested and generated writes" do
    claim.apply_accounting_approve
    claim.travel = 90
    expect { claim.apply_accounting_revise(reason: "Extra") }.to raise_error(ActiveRecord::RecordInvalid)
    expect { claim.apply_accounting_withdraw }.to raise_error(ActiveRecord::RecordNotDestroyed)
    expect(movement.reload.update(description: "Changed")).to be(false)
    changes = movement.reload.amounts.map { |line| {id: line.id, amount: line.amount * 2} }
    expect(movement.update(amounts_attributes: changes)).to be(false)
    expect(movement.reload.amounts.map(&:amount)).to match_array([40, 40, 80])
    movement.reference = nil
    expect(movement.destroy).to be(false)
    expect(movement.reload.destroy).to be(false)
    expect(book.account_expenses.balance).to eq(80)
  end

  it "prevents duplicate identities and never infers a target from collection order" do
    original = movement.id
    expect { claim.apply_accounting_submit }.to raise_error(ActiveRecord::RecordInvalid)
    expect(claim.accounting_entry_for(:reimbursement).id).to eq(original)
    expect { claim.apply_accounting_effect(:unknown) }.to raise_error(KeyError)
    expect { movement.update!(reference_key: "other") }.to raise_error(ActiveRecord::RecordInvalid)
    expect { movement.reload.amounts.first.update!(composition_key: "other") }.to raise_error(ActiveRecord::RecordInvalid)
  end

  it "lets Entry compose a manual movement independently of any reference" do
    manual = book.entries.build
    manual.assign_amounts(
      purchase: {side: :debit, account: account("expense"), amount: 6},
      payment: {side: :credit, account: account("cash"), amount: 6}
    )
    manual.save!
    expect(manual.reload).to be_posted
    expect(manual.reference).to be_nil
    expect(manual.amounts.length).to eq(2)
  end

  it "rolls back the triggering decision when the pending movement cannot post" do
    claim.travel = claim.lodging = 0
    claim.apply_accounting_revise(reason: "Awaiting receipts")
    expect { ClaimDecision.create!(claim: claim, name: "approved") }.to raise_error(StateMachines::InvalidTransition)
    expect(ClaimDecision.where(name: "approved")).to be_empty
    expect(movement.reload).not_to be_posted
  end
end
