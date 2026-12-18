class ApplicationMailer < ActionMailer::Base
  default from: ENV.fetch("MAILER_FROM", "auctions@example.org")
  layout "mailer"
end
