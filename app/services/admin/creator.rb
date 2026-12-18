module Admin
  # Creates an admin user, or promotes an existing user with that email. Used by bin/create_admin.
  class Creator
    class InvalidInput < StandardError; end

    Result = Data.define(:user, :created, :password)

    def self.call(...) = new(...).call

    def initialize(name:, email:, password: nil)
      @name = name.to_s.strip
      @email = email.to_s.strip.downcase
      @password = password.presence
    end

    def call
      raise InvalidInput, "email is required" if @email.empty?
      raise InvalidInput, "email is not valid" unless @email.match?(URI::MailTo::EMAIL_REGEXP)

      if (user = User.find_by(email_address: @email))
        user.update!(role: :admin)
        return Result.new(user: user, created: false, password: nil)
      end

      raise InvalidInput, "name is required" if @name.empty?

      password = @password || SecureRandom.base58(20)
      user = User.create!(name: @name, email_address: @email, password: password, role: :admin,
                          must_change_password: @password.nil?)
      Result.new(user: user, created: true, password: @password ? nil : password)
    rescue ActiveRecord::RecordInvalid => e
      raise InvalidInput, e.record.errors.full_messages.to_sentence
    end
  end
end
