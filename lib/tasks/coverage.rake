namespace :coverage do
  desc "Merge coverage results and enforce the minimum in .coverage_minimum " \
       "(RESULTSETS=glob, default coverage/.resultset.json)"
  task :check do
    require "simplecov"
    files = Dir[ENV.fetch("RESULTSETS", "coverage/.resultset.json")]
    abort "No coverage results found. Run the tests first." if files.empty?

    minimum = Integer(File.read(File.expand_path("../../.coverage_minimum", __dir__)).strip)
    SimpleCov.collate(files, "rails") do
      skip %r{^/test/}
      skip %r{^/config/}
      skip %r{^/db/}
      minimum_coverage minimum
    end
  end
end
