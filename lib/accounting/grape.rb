# frozen_string_literal: true

module Accounting
  module Grape
    autoload :Helpers, "accounting/grape/helpers"
    autoload :Base, "accounting/grape/base"
    autoload :Presenters, "accounting/grape/presenters"
    autoload :Book, "accounting/grape/book/base"
    autoload :Entity, "accounting/grape/entity/base"
    autoload :Reference, "accounting/grape/reference/base"
    autoload :Consumer, "accounting/grape/consumer/base"
    autoload :AmountReference, "accounting/grape/amount_reference/base"
    autoload :Attachable, "accounting/grape/attachable/base"
    autoload :AttachmentTarget, "accounting/grape/attachment_target/base"
    autoload :Resources, "accounting/grape/resources"
  end
end
