# frozen_string_literal: true

module Accounting
  module Presenters
    class Attachment
      include ::Alba::Resource

      attributes :id, :created_at
    end
  end
end
