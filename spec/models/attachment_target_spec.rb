# frozen_string_literal: true

require "rails_helper"

class Accounting::Debtor < Accounting::Attachment
  validates :target, presence: true
end

class JournalParty < ActiveRecord::Base
  self.table_name = "departments"
  class_attribute :received, default: []
  accounting_attachable
  accounting_attachment_target metadata: proc { {name: name} } do
    events do
      attachment do
        created { |link| received << [id, :created, link.id] }
        destroyed { |link| received << [id, :destroyed, link.id] }
      end
    end
  end

  accounting_target_attachment_callback :validate do |link|
    link.errors.add(:target, :invalid) if name.blank?
  end
end

class Accounting::Approver < Accounting::Attachment
  validates :target, presence: true
end

class JournalProject < ActiveRecord::Base
  self.table_name = "trade_purchases"
  accounting_attachment_target
end

class Accounting::AllocatedDebit < Accounting::Amount
  debit

  def reverse_into(reversal)
    super.tap do |opposite|
      accounting_attachment_debtors.each do |link|
        opposite.accounting_attachment_debtors.build(target: link.target)
      end
    end
  end
end

RSpec.describe "Accounting attachments between records" do
  let(:customer) { JournalParty.create!(name: "Customer") }
  let(:approver) { JournalParty.create!(name: "Approver") }
  let(:project) { JournalProject.create!(id: customer.id) }
  let(:order) { CostCentre.create!(name: "Order") }
  let(:entry) { order.build_accounting_entry(book: create(:book)) }
  let(:line) { entry.amount_allocated_debits.build(account: account("cash"), amount: 30, reference: order) }

  it "links multiple targets and owners, preserving both references and distinct lines" do
    debtor = line.accounting_attachment_debtors.build(target: customer)
    line.accounting_attachment_approvers.build(target: approver)
    line.accounting_attachments.build(target: project)
    line.accounting_attachments.build(target: customer, metadata: {note: "Confirmation"})
    credit = entry.credit(account("capital"), 30)
    credit.accounting_attachment_debtors.build(target: customer)
    entry.accounting_attachments.build(target: customer)
    entry.save!
    expect(entry.reload.reference).to eq(order)
    expect(line.reload.reference).to eq(order)
    expect(debtor.reload.target_metadata).to eq("name" => "Customer")
    expect(customer.received).to include([customer.id, :created, debtor.id])

    reloaded = Accounting::Amount.includes(:accounting_attached_journal_parties, :accounting_attached_journal_projects).find(line.id)
    expect(reloaded.accounting_attached_journal_parties).to contain_exactly(customer, approver)
    expect(reloaded.accounting_attached_journal_projects).to contain_exactly(project)
    targets = JournalParty.includes(:accounting_amounts_through_attachments, :accounting_entries_through_attachments,
                                    :accounting_allocated_debits_through_attachments).find(customer.id)
    expect(targets.accounting_amounts_through_attachments).to contain_exactly(line, credit)
    expect(targets.accounting_entries_through_attachments).to contain_exactly(entry)
    expect(targets.accounting_allocated_debits_through_attachments).to contain_exactly(line)
    expect(customer.accounting_target_attachment_debtors.map(&:owner)).to match_array([line, credit])
    expect(customer.accounting_attachments).to be_empty
    expect(project.accounting_amounts_through_attachments).to contain_exactly(line)
    expect(entry.book.amounts.where(id: customer.accounting_amounts_through_attachments.select(:id)).total).to eq(60)
    typed = Accounting::Attachment.includes(:target_of_journal_party, :target_of_journal_project, :owner_of_amount)
    expect(typed.find(debtor.id).target_instance).to eq(customer)
    expect(typed.find_by!(target: project).target_instance).to eq(project)
    expect(typed.find(debtor.id).owner_instance).to eq(line)
    opposite = entry.build_reversal.credit_amounts.first
    expect(opposite.accounting_attachment_debtors.map(&:target)).to eq([customer])
    expect(opposite.accounting_attachment_approvers).to be_empty
  end

  it "separates a debtor from an approver across sales and a receipt" do
    book = entry.book
    receivable = account("accounts_receivable")
    debt = entry.debit(receivable, 100, reference: order)
    debt.accounting_attachment_debtors.build(target: customer)
    debt.accounting_attachment_approvers.build(target: approver)
    entry.credit(account("revenue"), 100)
    entry.save!
    receipt = book.entries.build
    receipt.debit(account("cash"), 40)
    paid = receipt.credit(receivable, 40, reference: order)
    paid.accounting_attachment_debtors.build(target: customer)
    receipt.save!
    separate = book.entries.build
    other = separate.debit(receivable, 100)
    other.accounting_attachment_debtors.build(target: approver)
    other.accounting_attachment_approvers.build(target: customer)
    separate.credit(account("revenue"), 100)
    separate.save!

    position = debt.book_account
    links = customer.accounting_amounts_through_attachments.merge(Accounting::Debtor.all)
    rows = position.amounts.where(id: links.select(:id))
    expect(rows).to match_array([debt, paid])
    expect(rows.net_movement(normal_side: :debit)).to eq(60)
    expect(position.balance).to eq(160)
    expect(book.trial_balance).to be_zero
    customer.update!(name: "New name")
    expect(debt.accounting_attachment_debtors.reload.sole.target_metadata).to eq("name" => "Customer")
    expect(debt.reload.reference).to eq(order)
  end

  it "removes only the selected link and keeps the related records and other links" do
    movement = create(:entry, state: :pending)
    link = customer.build_accounting_target_attachment(owner: movement)
    link.save!
    other = movement.accounting_attachments.create!(target: approver)
    expect(customer.destroy).to be(false)
    expect { customer.accounting_target_attachments.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { movement.accounting_attached_journal_parties.clear }.to raise_error(ActiveRecord::DeleteRestrictionError)
    expect { customer.accounting_entries_through_attachments.delete(movement) }.to raise_error(ActiveRecord::DeleteRestrictionError)
    movement.accounting_attachments.destroy(link)
    expect(customer.received).to include([customer.id, :destroyed, link.id])
    expect(customer.reload.accounting_entries_through_attachments).to be_empty
    expect(movement.reload.accounting_attachments).to contain_exactly(other)
    movement.destroy!
    expect(approver.reload.accounting_target_attachments).to be_empty
    expect(customer.destroy).to be_truthy
  end

  it "supports both directions on the same class and can create links through generated readers" do
    customer.accounting_attached_journal_parties << approver
    expect(approver.accounting_journal_parties_through_attachments).to contain_exactly(customer)
    expect(approver.accounting_attached_journal_parties).to be_empty
    expect(customer.accounting_target_attachments).to be_empty
  end

  it "keeps standalone evidence and rejects unregistered, missing or invalid targets" do
    movement = create(:entry)
    expect(movement.accounting_attachments.create!(metadata: {note: "Receipt"}).target).to be_nil
    expect(movement.accounting_attachment_debtors.build).not_to be_valid
    expect(movement.accounting_attachments.build(target: Department.create!)).not_to be_valid
    expect(movement.accounting_attachments.build(target: JournalParty.new(name: "New"))).not_to be_valid
    expect(movement.accounting_attachments.build(target: JournalParty.create!)).not_to be_valid
    expect(movement.accounting_attachments.build(target_type: "JournalParty")).not_to be_valid
  end
end
