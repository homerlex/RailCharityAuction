module Payments
  # Recurring (every 10 minutes). Two jobs:
  # - Abandoned attempts: an attempt still `pending` after sweep_after means the process died between
  #   the gateway call and recording its result (the gateway call itself times out within seconds).
  #   It is marked `unknown` and reconciled now, by its original idempotency key.
  # - Unknown attempts older than sweep_after whose reconcile job was lost are re-checked.
  # Attempts past the reconcile limit are left for an admin.
  class SweepUnknownJob < ApplicationJob
    queue_as :default

    def perform
      cutoff = Rails.configuration.x.payments.sweep_after.ago

      PaymentAttempt.pending.where(updated_at: ...cutoff).find_each do |attempt|
        Settle.abandoned(attempt)
        ReconcileJob.perform_later(attempt.id)
      end

      PaymentAttempt.unknown
        .where(updated_at: ...cutoff)
        .where(reconcile_count: ...Rails.configuration.x.payments.reconcile_limit)
        .find_each { |attempt| ReconcileJob.perform_later(attempt.id) }
    end
  end
end
