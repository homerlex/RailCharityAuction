ENV["RAILS_ENV"] ||= "test"

# Coverage. Each parallel worker writes its own result; SimpleCov merges them (and any system-test
# run) into coverage/.resultset.json. The minimum is enforced when COVERAGE_CHECK=1 (CI, bin/ci),
# so running a single test file locally doesn't fail on coverage.
require "simplecov"
SimpleCov.command_name(ENV.fetch("COVERAGE_NAME", "test"))
SimpleCov.start "rails" do
  enable_coverage :line
  skip %r{^/test/}
  skip %r{^/config/}
  skip %r{^/db/}
  group "Services", "app/services"
  group "Seeds", "lib/seeds"
  minimum_coverage Integer(File.read(File.expand_path("../.coverage_minimum", __dir__)).strip) if ENV["COVERAGE_CHECK"] == "1"
end

require_relative "../config/environment"
require "rails/test_help"
require_relative "test_helpers/session_test_helper"
require_relative "test_helpers/factory_helper"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    parallelize_setup do |worker|
      SimpleCov.command_name "#{SimpleCov.command_name}-#{worker}"
      Rails.configuration.x.rate_limit_store.clear
    end

    parallelize_teardown do |_worker|
      SimpleCov.result
    end

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    include FactoryHelper
    include ActiveJob::TestHelper
    include ActionMailer::TestHelper
    # turbo-rails only adds this once Action Cable has loaded, which depends on which test a parallel
    # worker runs first; include it explicitly so assert_turbo_stream_broadcasts is always there.
    require "turbo/broadcastable/test_helper"
    include Turbo::Broadcastable::TestHelper

    setup { Rails.configuration.x.rate_limit_store.clear }
  end
end
