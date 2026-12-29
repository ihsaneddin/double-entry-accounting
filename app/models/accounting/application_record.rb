# frozen_string_literal: true

module Accounting
  class ApplicationRecord < Accounting.config.application_record_base_constant
    self.abstract_class = true

    # The class reloaded from the row must be the one whose rules ran on save.
    validate do
      next unless has_attribute?(:type)

      errors.add(:type, :fixed) if persisted? && will_save_change_to_type?
      next if self.class.base_class? && type.nil?

      errors.add(:type, :invalid) unless type == self.class.sti_name
    end

    def self.table_name_prefix
      "accounting_"
    end

    def self.ransackable_attributes(_actor = nil)
      %w[id generic]
    end

    def self.ransortable_attributes(actor = nil)
      ransackable_attributes(actor) & column_names
    end

    def self.ransackable_associations(_actor = nil)
      []
    end

    class << self
      private

      def register_cycle_events
        %i[created updated saved destroyed].each { |event| register_callback_event(event) }
        return unless base_class?

        after_create { publish_callback_event(:created) }
        after_update { publish_callback_event(:updated) }
        after_save { publish_callback_event(:saved) }
        after_destroy { publish_callback_event(:destroyed) }
      end

      def register_callback_event(event)
        family = base_class.eventable_bus_name
        register_events(event, bus: family, prefix: "") unless eventable_bus.registered?(family, event)
        specific = :"#{name.demodulize.underscore}_#{event}"
        register_events(event) unless eventable_bus.registered?(eventable_bus_name, specific)
      end
    end

    def accounting_event_participants
      {}
    end

    protected

    # Destruction can run with an unsaved reassignment still on the object.
    def persisted_participant(relation)
      reflection = self.class.reflect_on_association(relation)
      key = reflection.foreign_key
      type = reflection.foreign_type
      return public_send(relation) unless will_save_change_to_attribute?(key) || (type && will_save_change_to_attribute?(type))

      id = attribute_in_database(key)
      return unless id

      klass = type ? self.class.polymorphic_class_for(attribute_in_database(type)) : reflection.klass
      klass.find_by(id: id)
    end

    def publish_callback_event(event, **details)
      changes = saved_changes.deep_dup unless destroyed?
      payload = {object: self, changes: changes, **accounting_event_participants, **details}
      AfterCommitEverywhere.after_commit(connection: self.class.connection) do
        publish_event(event, prefix: "", bus: self.class.base_class.eventable_bus_name, **payload)
        publish_event(event, **payload)
      end
    end
  end
end
