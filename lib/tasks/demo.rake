namespace :demo do
  desc 'Add demo data: bin/rails "demo:seed[200,50]" (items, users). See bin/seed_demo for all options.'
  task :seed, %i[items users] => :environment do |_task, args|
    Seeds::Demo.new(items: args[:items] || 200, users: args[:users] || 50).call
  end
end
