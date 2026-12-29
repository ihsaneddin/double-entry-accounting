# frozen_string_literal: true

module Accounting
  module Controllers
    module Concerns
      autoload :QueryParams, "accounting/controllers/concerns/query_params"
      autoload :CurrentEntity, "accounting/controllers/concerns/current_entity"
      autoload :CurrentReference, "accounting/controllers/concerns/current_reference"
      autoload :CurrentConsumer, "accounting/controllers/concerns/current_consumer"
      autoload :CurrentAmountReference, "accounting/controllers/concerns/current_amount_reference"
      autoload :CurrentAttachable, "accounting/controllers/concerns/current_attachable"
    end
  end
end
