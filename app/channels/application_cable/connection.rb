module ApplicationCable
  # Guests may connect too: item pages stream neutral, public content only.
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      self.current_user = find_user
    end

    private
      def find_user
        Session.find_by(id: cookies.signed[:session_id])&.user if cookies.signed[:session_id]
      end
  end
end
