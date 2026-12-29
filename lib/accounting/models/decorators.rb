# frozen_string_literal: true

module Accounting
  module Models
    module Extensions
    end

    module Decorators
      module Entry
        autoload :Object, "accounting/models/decorators/entry/object"
      end

      module Attachment
        autoload :Object, "accounting/models/decorators/attachment/object"
      end

      module Book
        autoload :Object, "accounting/models/decorators/book/object"
      end

      module Amount
        autoload :Object, "accounting/models/decorators/amount/object"
        autoload :Debit, "accounting/models/decorators/amount/debit"
        autoload :Credit, "accounting/models/decorators/amount/credit"
      end

      module Account
        autoload :Object, "accounting/models/decorators/account/object"
      end

      module BookAccount
        autoload :Object, "accounting/models/decorators/book_account/object"
      end

      module Statement
        autoload :Object, "accounting/models/decorators/statement/object"
        autoload :MovementStatement, "accounting/models/decorators/statement/movement_statement"
      end

      autoload :AccountingEntity, "accounting/models/decorators/accounting_entity"
      autoload :AccountingAttachmentTarget, "accounting/models/decorators/accounting_attachment_target"
      autoload :AccountingAttachable, "accounting/models/decorators/accounting_attachable"
      autoload :AccountingStatementConsumer, "accounting/models/decorators/accounting_statement_consumer"
      autoload :AccountingAmountReference, "accounting/models/decorators/accounting_amount_reference"
      autoload :AccountingReference, "accounting/models/decorators/accounting_reference"
    end
  end
end
