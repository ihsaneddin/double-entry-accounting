# frozen_string_literal: true

require "logger"
require "rails"
require "active_record/railtie"
require "plugins"
require "state_machines-activerecord"
require "alba"
require "after_commit_everywhere"
require "closure_tree"
require "ransack"
require_relative "accounting/version"
require_relative "accounting/configuration"
require_relative "accounting/models/decorators"
require_relative "accounting/engine"

module Accounting
  autoload :Controllers, "accounting/controllers"
  autoload :Subscribers, "accounting/subscribers"
  autoload :Presenters, "accounting/presenters"
  autoload :Grape, "accounting/grape"

  mattr_accessor :configuration, default: Configuration

  def self.config
    configuration
  end

  def self.setup(&block)
    config.setup(&block)
  end

  def self.decorators
    Models::Decorators
  end
end

require_relative "accounting/subscribers"
require_relative "accounting/railtie"
