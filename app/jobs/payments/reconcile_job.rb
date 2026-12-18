module Payments
  # Settles an attempt whose gateway result is unknown (timeout). Retries with backoff while the
  # gateway keeps timing out, up to config.x.payments.reconcile_limit tries.
  class ReconcileJob < ApplicationJob
    queue_as :default
    discard_on ActiveRecord::RecordNotFound

    def perform(attempt_id)
      attempt = PaymentAttempt.find(attempt_id)
      return unless attempt.unknown?

      if Reconcile.call(attempt) == :retry
        self.class.set(wait: (attempt.reload.reconcile_count**2).minutes).perform_later(attempt.id)
      end
    end
  end
end
