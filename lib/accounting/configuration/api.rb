# frozen_string_literal: true

module Accounting
  module Configuration
    module Api
      include ::Plugins::Configuration::Api::Core
      self.authorize = proc { false }
    end
  end
end
