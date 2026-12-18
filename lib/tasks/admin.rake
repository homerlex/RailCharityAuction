namespace :admin do
  desc 'Create an admin, or promote an existing user: bin/rails "admin:create[Jane Doe,jane@example.org]"'
  task :create, %i[name email] => :environment do |_task, args|
    result = Admin::Creator.call(name: args[:name], email: args[:email])
    if result.created
      puts "Created admin #{result.user.name} <#{result.user.email_address}>."
      puts "Temporary password (shown once): #{result.password}"
    else
      puts "#{result.user.email_address} already existed: promoted to admin."
    end
  rescue Admin::Creator::InvalidInput => e
    abort "Error: #{e.message}\nUsage: bin/rails \"admin:create[Jane Doe,jane@example.org]\""
  end
end
