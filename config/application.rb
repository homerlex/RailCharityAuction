require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module RailCharityAuction
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # Mission Control – Jobs (/admin/jobs) is protected by our own admin check (Admin::BaseController),
    # not HTTP basic auth. These must be set here: the engine reads them before app initializers run.
    config.mission_control.jobs.base_controller_class = "Admin::BaseController"
    config.mission_control.jobs.http_basic_auth_enabled = false
    # Always inspect Solid Queue (tests run jobs on the :test adapter but keep Solid Queue tables).
    config.mission_control.jobs.adapters = [ :solid_queue ]

    # Times are stored in UTC and shown in the app time zone.
    config.time_zone = ENV.fetch("APP_TIME_ZONE", "Eastern Time (US & Canada)")
    # config.eager_load_paths << Rails.root.join("extras")
  end
end
