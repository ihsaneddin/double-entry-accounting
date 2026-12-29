# frozen_string_literal: true

class ExpenseClaim < ActiveRecord::Base
  self.table_name = "departments"
  attr_accessor :book, :travel, :lodging

  accounting_reference do
    defaults do
      entry do
        book :book
      end
    end
    entries do
      reimbursement do
        attributes { {state: :pending} }
        amounts do
          travel do
            account { Accounting::Account.find_by!(definition_key: "expense") }
            debit :travel
            condition { travel.positive? }
          end
          lodging do
            account { Accounting::Account.find_by!(definition_key: "expense") }
            debit :lodging
            condition { lodging.positive? }
          end
          payable do
            account { Accounting::Account.find_by!(definition_key: "accounts_payable") }
            credit { travel + lodging }
          end
        end
      end
    end

    effects do
      submit do
        entry :reimbursement
        action :create
        amounts %i[travel lodging payable]
        callbacks do
          submitted do
            name :after_create
          end
        end
      end
      revise do
        entry :reimbursement
        attributes { |change| {description: change.fetch(:reason)} }
        amounts %i[travel lodging payable]
      end
      approve do
        entry :reimbursement
        event :post
        callbacks do
          approved do
            target "ClaimDecision"
            name :after_create
            source :claim
            condition { name == "approved" }
          end
        end
      end
      withdraw do
        entry :reimbursement
        action :destroy
      end
    end
  end

  # Approval fixes this claim's movement even while the Book is open.
  accounting_entry_callback :validate, source: :stored_reference do |entry|
    if entry.posted_in_database?
      entry.errors.add(:base, :fixed)
    end
  end

  accounting_entry_callback :before_destroy, source: :stored_reference do |entry|
    if entry.posted_in_database?
      entry.errors.add(:base, :fixed)
      throw :abort
    end
  end
end
