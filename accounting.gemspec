require_relative "lib/accounting/version"

Gem::Specification.new do |spec|
  spec.name = "accounting"
  spec.version = Accounting::VERSION
  spec.authors = ["Ihsan Eddin"]
  spec.homepage = "https://github.com/ihsaneddin/double-entry-accounting"
  spec.summary = "Double-entry accounting models for Rails"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.0.3"
  spec.files = Dir["{app,config,lib}/**/*", "MIT-LICENSE", "README.md", "CHANGELOG.md"].select { |path| File.file?(path) }
  spec.add_dependency "rails", "~> 7.0.2", ">= 7.0.2.2"
  spec.add_dependency "alba", ">= 3", "< 5"
  spec.add_dependency "after_commit_everywhere", "~> 1.6"
  spec.add_dependency "closure_tree", ">= 7.4", "< 10"
  spec.add_dependency "grape", ">= 1.6.2", "< 3"
  spec.add_dependency "grape-entity", ">= 0.10.2", "< 2"
  spec.add_dependency "ransack", ">= 3.1", "< 5"
  spec.add_dependency "sidekiq", ">= 6.5.12", "< 8"
  spec.add_dependency "state_machines-activerecord", ">= 0.9", "< 1"
  spec.add_dependency "store_model", "~> 4.0"
  spec.add_dependency "pg", "~> 1.5"
  spec.add_dependency "plugins", "~> 1.2.0"
  spec.add_development_dependency "pagy", "~> 6.5"
  spec.add_development_dependency "rspec-rails", "~> 7.1"
  spec.add_development_dependency "factory_bot_rails", "~> 6.5"
  spec.add_development_dependency "database_cleaner-active_record", "~> 2.2"
end
