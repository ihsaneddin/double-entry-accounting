require "bundler/gem_tasks"

desc "Run the engine suite on a private PostgreSQL cluster"
task :spec do
  sh "bin/test"
end

task test: :spec
task default: :spec
