# frozen_string_literal: true

module Accounting
  class BookAccountWorker < ::Accounting.config.sidekiq.worker_class_constant
    sidekiq_options(**::Accounting.config.sidekiq.options)
    self.model = ::Accounting::BookAccount

    attr_reader :book_id

    def perform(id, action, book_id, *args)
      @book_id = book_id
      super(id, action, *args)
    end

    def refresh_cached_balance(from = nil, to = nil)
      resource do |position|
        position.cached_balance(from: from && Date.iso8601(from), to: to && Date.iso8601(to), force: true)
      end
    end

    protected

    def model
      super.where(book_id: book_id)
    end
  end
end
