# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "rbconfig"

# Use a separate cluster for each run, including direct bundle exec rspec calls.
%w[DATABASE_URL PGHOST PGPORT PGUSER PGDATABASE PGSERVICE].each { |key| ENV.delete(key) }
directory = Dir.mktmpdir("accounting-spec.")
ENV["ACCOUNTING_TEST_SOCKET"] = directory
data = File.join(directory, "data")
at_exit do
  if File.exist?(File.join(data, "postmaster.pid"))
    system("pg_ctl", "-D", data, "-m", "immediate", "-w", "stop", out: File::NULL, exception: true)
  end
  FileUtils.remove_entry_secure(directory)
end

system("initdb", "-D", data, "-A", "trust", "-E", "UTF8", "--no-locale", out: File::NULL, exception: true)
system("pg_ctl", "-D", data, "-o", "-F -k #{directory} -h ''", "-l", File.join(directory, "log"),
       "-w", "start", out: File::NULL, exception: true)
system(RbConfig.ruby, File.expand_path("pre_install.rb", __dir__), exception: true)
