# Small helper for string-backed status columns: transitions are declared once and every
# change goes through #transition_to!, which raises on a move the table doesn't allow.
module StateMachine
  extend ActiveSupport::Concern

  class InvalidTransition < StandardError; end

  class_methods do
    def transitions(map = nil)
      return @transitions if map.nil?

      @transitions = map.transform_keys(&:to_s).transform_values { |targets| Array(targets).map(&:to_s) }
    end
  end

  def can_transition_to?(target)
    self.class.transitions.fetch(status.to_s, []).include?(target.to_s)
  end

  # Assigns the new status (and any extra attributes) and saves. Raises on a disallowed move.
  def transition_to!(target, **attributes)
    unless can_transition_to?(target)
      raise InvalidTransition, "#{self.class.name} ##{id}: cannot go from #{status} to #{target}"
    end

    update!(status: target.to_s, **attributes)
  end
end
