# frozen_string_literal: true

module Accounting
  module Models::Extensions::Amounts::OnEntry
    def load_target
      return super if amount_class.base_class?

      complete = proxy_association.owner.association(:amounts)
      if loaded? && !complete.loaded?
        # Keep the preloaded instances and their nested associations.
        target.each { |line| complete.add_to_target(line) unless complete.target.include?(line) }
      else
        complete.load_target
      end
      proxy_association.target = complete.target.select { |line| amount_class.includes_amount?(line) }
    end

    # Rails normally answers these directly from a cached association. A line
    # may have joined or left this side through a different generated reader.
    %i[size empty? include?].each do |method|
      define_method(method) do |*args|
        load_target if equal?(proxy_association.reader)
        super(*args)
      end
    end

    def total(**range)
      return super if range.any? || !equal?(proxy_association.reader)

      reject(&:marked_for_destruction?).sum(BigDecimal("0")) { |line| line.book_amount.to_d }
    end

    # Collection#clear uses delete_all, bypassing Entry validation and callbacks.
    def delete_all(*)
      entry = proxy_association.owner
      if entry.persisted?
        entry.errors.add(:base, :incomplete_entry)
        raise ActiveRecord::RecordNotSaved.new(entry.errors.full_messages.to_sentence, entry)
      end

      lines = to_a
      delete(*lines)
      lines.length
    end

    def invalidate_balances
      ::Accounting::BookAccount.invalidate_balances(select(:book_account_id))
    end
  end
end
