# frozen_string_literal: true

module Accounting
  module Grape
    module Resources
      class Statements < ::Accounting::Grape::Resources::Base
        include ::Accounting::Grape::Helpers::Statements

        inheritable_class_attribute :statement_name
        self.statement_name = "statement"

        fetch_resource_and_collection! do
          model_klass { statement_class }
        end

        def self.draw(path = "statements", **options, &block)
          api = duplicate(self)
          api.statement_name = path.to_s.singularize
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
