# frozen_string_literal: true

module Accounting
  module Configuration
    module Sidekiq
      extend ::Plugins::Decorators::ConfigBuilder

      mattr_accessor :options, default: {queue: "accounting", retry: 3}
      mattr_accessor :append_queue, default: false
      mattr_accessor :worker_class, default: "Accounting::Worker"
      mattr_accessor :callbacks, default: plugins_config.build(before: nil, after: nil, ensure: nil)

      def self.setup(&block)
        block.arity.zero? ? instance_eval(&block) : yield(self)
      end

      def self.callbacks(&block)
        block ? @@callbacks.setup(&block) : @@callbacks
      end

      def self.worker_class_constant
        worker_class.constantize
      end

      def self.append_queue_to(config)
        queue = options.fetch(:queue).to_s
        config.queues = config.queues + [queue] unless config.queues.include?(queue)
      end
    end
  end
end
