# frozen_string_literal: true

module Accounting
  # Rails nullifies foreign keys or deletes join rows without saving their owner.
  # These collections may select records, but cannot detach them that way.
  module Models::Extensions::RestrictRemoval
    def self.options(**options)
      options.merge(before_remove: Array(options[:before_remove]) | [self],
                    extend: Array(options[:extend]) | [self])
    end

    def self.before_remove(_owner, record)
      raise ActiveRecord::DeleteRestrictionError.new(record.class.model_name.collection) if record.persisted?
    end

    # CollectionProxy#clear skips before_remove.
    def delete_all(*)
      raise ActiveRecord::DeleteRestrictionError.new(klass.model_name.collection) if exists?

      0
    end
  end
end
