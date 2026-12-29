# frozen_string_literal: true

require "plugins/engine_callbacks"

module Accounting
  class Engine < ::Rails::Engine
    isolate_namespace Accounting
    config.generators.api_only = true

    initializer "accounting.loader", before: :set_autoload_paths do
      loader = Rails.autoloaders.main
      # closure_tree creates a sibling constant outside Zeitwerk's file map.
      loader.on_unload("Accounting::Book") do |book, _path|
        hierarchy = book.hierarchy_class
        name = hierarchy.name.demodulize
        if Accounting.const_defined?(name, false) && Accounting.const_get(name, false).equal?(hierarchy)
          Accounting.send(:remove_const, name)
        end
      end

      loader.push_dir(root.join("lib/accounting/models").to_s, namespace: ::Accounting::Models)
      host = Rails.root.join("lib/accounting")
      loader.push_dir(host.to_s, namespace: ::Accounting) if host.directory? && host != root.join("lib/accounting")
    end

    config.before_initialize do |app|
      locales = Rails.root.join("lib/accounting/config/locales")
      app.config.i18n.load_path += Dir[locales.join("**/*.yml")] if locales.directory?
    end

    config.to_prepare do
      Rails.autoloaders.main.eager_load_namespace(::Accounting::Models)
      Rails.autoloaders.main.eager_load_namespace(::Accounting)
    end

    extend ::Plugins::EngineCallbacks

    config.after_initialize do
      sidekiq = ::Accounting.config.sidekiq
      if sidekiq.append_queue
        require "sidekiq"
        ::Sidekiq.configure_server do |server|
          server.on(:startup) { sidekiq.append_queue_to(server) }
        end
      end
    end
  end
end
