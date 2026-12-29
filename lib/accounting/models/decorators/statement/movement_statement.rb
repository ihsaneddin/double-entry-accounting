# frozen_string_literal: true

module Accounting
  module Models::Decorators::Statement::MovementStatement
    extend ::Plugins::Decorators::ConfigBuilder

    def self.default_options
      {
        selection: nil,
        amounts: nil,
        normal_side: nil,
        details: proc { |_line| {} }
      }
    end

    module ClassMethods
      def movement_statement(**options, &block)
        trait = ::Accounting::Models::Decorators::Statement::MovementStatement
        trait.plugins_config.setup(self, "movement_statement_config", options, trait.default_options,
                                   method_prefix: "movement_statement", &block)
        define_inheritable_singleton_method(:movement_statement?) { true }
        include InstanceMethods
        include Hooks
      end
    end

    module Hooks
      extend ActiveSupport::Concern

      included do
        after_create_commit { @prepared_data = @prepared_consumer = nil }

        validate on: :create do
          unless @prepared_data && data == @prepared_data
            errors.add(:data, :invalid)
            next
          end

          errors.add(:book, :invalid) unless data["book_id"] == book_id
          unless data["consumer_id"] == consumer_id && data["consumer_type"] == consumer_type &&
                 consumer_metadata == @prepared_consumer
            errors.add(:consumer, :invalid)
          end
        end
      end
    end

    module InstanceMethods
      def initialize_dup(other)
        super
        @prepared_data = @prepared_consumer = nil
      end

      def rows
        data.fetch("rows")
      end

      %i[opening_balance total_debit total_credit balance].each do |field|
        define_method(field) { BigDecimal(data.fetch(field.to_s).to_s) }
      end

      def prepare(from: book.period.from, to: book.period.to, **selection)
        raise ActiveRecord::ReadOnlyRecord, "A retained statement cannot be rebuilt" unless new_record?

        @prepared_data = nil
        # Journal writes lock the Book. Capture the figures and details at one revision.
        self.data = ::Accounting::Book.transaction do
          current = ::Accounting::Book.lock("FOR SHARE").find(book.id)
          raise ArgumentError, "Reload the Book after changing currency" if current.currency != book.currency

          self.consumer_metadata = if consumer&.accounting_statement_consumer?
                                     consumer.accounting_statement_consumer_metadata.deep_dup
                                   end
          criteria = movement_statement_config.get(:selection, selection)
          lines = movement_amounts(criteria || selection)
          options = movement_options(from, to)
          totals = lines.movement_totals(**options)
          rows = lines.with_running_balance(**options, opening: totals.fetch(:opening_balance)).map do |line|
            movement_row(line, line.running_balance)
          end
          options[:selection] = criteria if criteria
          options.merge(totals).merge(book_id: book.id, consumer_id: consumer_id, consumer_type: consumer_type,
                                      currency: book.currency, rows: rows).as_json.deep_dup
        end
        # The financial representation and addressee are accepted together.
        @prepared_consumer = consumer_metadata.deep_dup
        @prepared_data = data.deep_dup
        self
      end

      private

      def movement_amounts(selection)
        selected = movement_statement_config.get(:amounts, selection)
        unless selected.is_a?(ActiveRecord::Relation) && selected.klass <= ::Accounting::Amount
          raise ArgumentError, "Select a relation of accounting amounts"
        end
        raise ArgumentError, "Select the full statement before pagination" if selected.limit_value || selected.offset_value

        book.amounts.where(id: selected.except(:order).reselect(:id))
      end

      def movement_options(from, to)
        period = ::Accounting::Attributes::Book::Period.new(from: from, to: to)
        raise ArgumentError, period.errors.full_messages.to_sentence unless period.valid?

        side = movement_statement_config.normal_side.to_s
        raise ArgumentError, "Choose the statement's normal side" unless %w[debit credit].include?(side)

        {normal_side: side, from: period.from, to: period.to}
      end

      def movement_row(line, running)
        entry = line.entry
        details = movement_statement_config.get(:details, line)
        raise ArgumentError, "Statement row details must be a hash" unless details.is_a?(Hash)

        {entry_id: entry.id, amount_id: line.id, book_account_id: line.book_account_id,
         reference_type: entry.reference_type, reference_id: entry.reference_id,
         amount_reference_type: line.reference_type, amount_reference_id: line.reference_id,
         date: entry.date, description: entry.description,
         debit: line.debit? ? line.book_amount : nil, credit: line.credit? ? line.book_amount : nil,
         balance: running, details: details}
      end
    end

    extend ::Accounting::Models::Decorators::Statement::Object
  end
end
