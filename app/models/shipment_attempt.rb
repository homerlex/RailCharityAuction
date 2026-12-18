class ShipmentAttempt < ApplicationRecord
  belongs_to :shipment

  enum :outcome, { success: "success", duplicate: "duplicate", timeout: "timeout", transient_error: "transient_error",
                   permanent_error: "permanent_error", idempotency_conflict: "idempotency_conflict" },
       validate: { allow_nil: true }

  # Records how a call ended. `result_or_error` is a processor Result or an exception.
  def finish!(outcome, result_or_error)
    attrs = { outcome: outcome, duration_ms: ((Time.current - created_at) * 1000).round }
    if result_or_error.is_a?(Exception)
      attrs[:error_message] = result_or_error.message
      attrs[:response] = { error: result_or_error.class.name, message: result_or_error.message }
    else
      attrs[:response] = result_or_error.raw || {}
    end
    update!(attrs)
  end
end
