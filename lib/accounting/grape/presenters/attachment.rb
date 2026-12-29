# frozen_string_literal: true

module Accounting
  module Grape
    module Presenters
      class Attachment < Base
        expose :id, :created_at
      end
    end
  end
end
