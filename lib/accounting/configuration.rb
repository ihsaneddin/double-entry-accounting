# frozen_string_literal: true

module Accounting
  module Configuration
    autoload :Api, "accounting/configuration/api"
    autoload :GrapeApi, "accounting/configuration/grape_api"
    autoload :Models, "accounting/configuration/models"
    autoload :Controllers, "accounting/configuration/controllers"
    autoload :Sidekiq, "accounting/configuration/sidekiq"

    include ::Plugins::Configuration::Core

    def self.set_default_book(book = nil, &block)
      models.book.default = block || book
    end

    mattr_accessor :models, default: Models
    mattr_accessor :sidekiq, default: Sidekiq

    self.api = Api
    self.grape_api = GrapeApi
    mattr_accessor :controllers, default: Controllers
    mattr_accessor :application_record_base, default: "ActiveRecord::Base"
    mattr_accessor :enabled_api

    def self.application_record_base_constant
      application_record_base.constantize
    end
  end
end
