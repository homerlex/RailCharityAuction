# Development only: fills the database with demo data (see bin/seed_demo for options).
# Other environments do nothing here; in particular `bin/ci` runs db:seed:replant in the test env.
Seeds::Demo.new.call if Rails.env.development?
