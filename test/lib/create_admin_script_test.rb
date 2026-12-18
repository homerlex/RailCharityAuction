require "test_helper"
require "open3"

# Exercises bin/create_admin end to end (argument handling and exit codes).
class CreateAdminScriptTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("bin/create_admin").to_s

  def run_script(*args, stdin: "")
    env = { "RAILS_ENV" => "test", "DATABASE_URL" => nil }
    Open3.capture3(env, "ruby", SCRIPT, *args, stdin_data: stdin)
  end

  test "missing arguments print usage and exit non-zero" do
    _out, err, status = run_script("--email", "x@example.com")
    assert_equal 64, status.exitstatus
    assert_match "Usage: bin/create_admin", err
  end

  test "unknown options print usage" do
    _out, err, status = run_script("--bogus")
    assert_equal 64, status.exitstatus
    assert_match "Usage", err
  end
end
