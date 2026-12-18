module Shipping
  # Recurring (every 10 minutes): finds shipments stuck in `requested` past the cutoff (well beyond
  # the normal retry window) and re-enqueues them. At the reconcile cap the shipment is marked failed.
  # Looks only at shipment rows, never at Solid Queue's tables. Each shipment is locked and checked
  # again before anything changes: its label job may have finished since the query ran.
  class ReconcileJob < ApplicationJob
    queue_as :default

    def perform
      cutoff = Rails.configuration.x.shipping.stuck_after.ago
      Shipment.stuck(cutoff).find_each { |shipment| reconcile(shipment, cutoff) }
    end

    private
      def reconcile(shipment, cutoff)
        action = shipment.with_lock do
          next unless shipment.stuck?(cutoff)
          next :fail if shipment.reconcile_count >= Rails.configuration.x.shipping.reconcile_limit

          shipment.update!(reconcile_count: shipment.reconcile_count + 1, last_attempted_at: Time.current)
          :requeue
        end

        case action
        when :fail then MarkFailed.call(shipment.id, "stuck, reconcile limit reached", kind: :stuck)
        when :requeue then RequestLabelJob.perform_later(shipment.id)
        end
      end
  end
end
