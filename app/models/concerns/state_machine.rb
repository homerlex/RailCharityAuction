# Small helper for string-backed status columns: transitions are declared once and every
# change goes through #transition_to!, which raises on a move the table doesn't allow.
#
# transition_to! locks the row and reloads it before checking, so the check runs against the
# status in the database, not a copy loaded earlier (another request may have moved it since).
# The record must have no unsaved changes: save them first, or pass them as attributes.
#
# Lock order when a change spans records: order -> shipment -> payment attempts / shipment attempts.
module StateMachine
  extend ActiveSupport::Concern

  class InvalidTransition < StandardError; end

  class_methods do
    def transitions(map = nil)
      return @transitions if map.nil?

      @transitions = map.transform_keys(&:to_s).transform_values { |targets| Array(targets).map(&:to_s) }
    end
  end

  # Checks the in-memory status: fine for display, not for deciding a change (use transition_to!).
  def can_transition_to?(target)
    self.class.transitions.fetch(status.to_s, []).include?(target.to_s)
  end

  # Locks and reloads the row, then assigns the new status (and any extra attributes) and saves.
  # Raises InvalidTransition on a move the table doesn't allow from the current database status.
  def transition_to!(target, **attributes)
    with_lock do
      unless can_transition_to?(target)
        raise InvalidTransition, "#{self.class.name} ##{id}: cannot go from #{status} to #{target}"
      end

      update!(status: target.to_s, **attributes)
    end
  end
end
