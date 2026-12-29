# frozen_string_literal: true

module Accounting
  module Grape
    module Helpers
      autoload :QueryParams, "accounting/grape/helpers/query_params"
      autoload :Authorize, "accounting/grape/helpers/authorize"
      autoload :Books, "accounting/grape/helpers/books"
      autoload :Entries, "accounting/grape/helpers/entries"
      autoload :Statements, "accounting/grape/helpers/statements"
      autoload :BookAccounts, "accounting/grape/helpers/book_accounts"
      autoload :Amounts, "accounting/grape/helpers/amounts"
      autoload :Attachments, "accounting/grape/helpers/attachments"
      autoload :Entities, "accounting/grape/helpers/entities"
      autoload :References, "accounting/grape/helpers/references"
      autoload :Consumers, "accounting/grape/helpers/consumers"
      autoload :AmountReferences, "accounting/grape/helpers/amount_references"
      autoload :Attachables, "accounting/grape/helpers/attachables"
      autoload :AttachmentTargets, "accounting/grape/helpers/attachment_targets"

      def self.included(base)
        base.helpers HelperMethods
      end

      module HelperMethods
        def presenter_local_options(options = params)
          options.merge(current_user: current_user, resource_context: resource_context)
        end
      end
    end
  end
end
