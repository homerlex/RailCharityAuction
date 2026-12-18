module Payments
  # Recurring (every 10 minutes): re-checks unknown attempts older than 15 minutes, in case their
  # reconcile job was lost. Attempts past the reconcile limit are left for an admin.
  class SweepUnknownJob < ApplicationJob
    queue_as :default

    def perform
      cutoff = Rails.configuration.x.payments.sweep_after.ago
      PaymentAttempt.unknown
        .where(updated_at: ...cutoff)
        .where(reconcile_count: ...Rails.configuration.x.payments.reconcile_limit)
        .find_each { |attempt| ReconcileJob.perform_later(attempt.id) }
    end
  end
end
