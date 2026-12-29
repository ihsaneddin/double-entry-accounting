# frozen_string_literal: true

require "sidekiq"

module Accounting
  class Worker
    include ::Sidekiq::Worker

    attr_accessor :id
    class_attribute :model

    def perform(id, action, *args)
      @resource = nil
      self.id = id
      callback(:before)
      public_send(action, *args)
      callback(:after)
    ensure
      callback(:ensure)
    end

    protected

    def resource
      return unless model

      @resource ||= model.find_by_id(id)
      yield @resource if block_given? && @resource
    end

    def model
      self.class.model
    end

    def callback(key, *args, config: ::Accounting.config.sidekiq.callbacks)
      return unless config.exists?(key)

      config.with_context(self) { config.public_send(key, *args) }
    end
  end
end
