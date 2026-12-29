# frozen_string_literal: true

module Accounting
  module Configuration
    module Controllers
      mattr_accessor :base_class, default: "ActionController::Base"
      mattr_accessor :layout, default: false
    end
  end
end
