# frozen_string_literal: true

module Accounting
  module Grape
    module Resources
      class Attachments < ::Accounting::Grape::Resources::Base
        include ::Accounting::Grape::Helpers::Attachments

        inheritable_class_attribute :attachment_name
        self.attachment_name = "attachment"

        fetch_resource_and_collection! do
          model_klass { attachment_class }
        end

        def self.draw(path = "attachments", **options, &block)
          api = duplicate(self)
          api.attachment_name = path.to_s.singularize
          api.class_exec(&block) if block
          subject = options.fetch(:subject, proc { model_class_constant })
          api.resources path.to_s.pluralize do
            if options.fetch(:index, true)
              params do
                optional :search, type: String
                optional :filter, type: Hash
                optional :sort, types: [String, Array[String]]
                optional :order_by, type: String
              end
              get "", authorize: [:read, subject], model_name: proc { model_klass }, resourceful: options[:resourceful],
                      action: "index", action_name: "index" do
                presenter records, locals: presenter_local_options
              end
            end

            if options.fetch(:show, true)
              get ":id", authorize: [:read, subject], model_name: proc { model_klass }, resourceful: options[:resourceful],
                         action: "show", action_name: "show" do
                presenter record, locals: presenter_local_options
              end
            end
          end
          api
        end
      end
    end
  end
end
