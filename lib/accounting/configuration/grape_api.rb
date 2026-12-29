# frozen_string_literal: true

module Accounting
  module Configuration
    module GrapeApi
      include ::Plugins::Configuration::GrapeApi::Core
      self.base_api_namespace = "Accounting::Grape"
      self.base_endpoint_class = "Accounting::Grape::Base"
      mattr_accessor :prefix
      self.authorize = proc { false }
    end
  end
end
