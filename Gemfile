source "https://rubygems.org"

if ENV["PLUGINS_PATH"]
  gem "plugins", path: ENV.fetch("PLUGINS_PATH")
else
  gem "plugins", git: "https://github.com/ihsaneddin/rails-engine-plugins.git", tag: "v1.2.0"
end
gem "state_machines-activerecord", git: "https://github.com/ihsaneddin/state_machines-activerecord.git", branch: "rails-7-0-fiber-fix"
gem "rake"
gemspec
