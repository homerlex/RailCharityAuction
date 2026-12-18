module Shipping
  # Recurring (every 10 minutes): finds shipments stuck in `requested` past the cutoff (well beyond
  # the normal retry window) and re-enqueues them. At the reconcile cap the shipment is marked failed.
  # Looks only at shipment rows, never at Solid Queue's tables.
  class ReconcileJob < ApplicationJob
    queue_as :default

    def perform
      Shipment.stuck.find_each do |shipment|
        if shipment.reconcile_count >= Rails.configuration.x.shipping.reconcile_limit
          MarkFailed.call(shipment.id, "stuck, reconcile limit reached", kind: :stuck)
        else
          shipment.update!(reconcile_count: shipment.reconcile_count + 1, last_attempted_at: Time.current)
          RequestLabelJob.perform_later(shipment.id)
        end
      end
    end
  end
end
