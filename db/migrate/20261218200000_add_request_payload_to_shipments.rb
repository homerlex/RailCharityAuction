# The exact request (address + parcel) sent to the shipping processor under the current idempotency
# key. Saved by the first call under a key and resent by every retry under it, so one key always
# carries one payload; cleared when the key rotates. Null until the first call.
class AddRequestPayloadToShipments < ActiveRecord::Migration[8.1]
  def change
    add_column :shipments, :request_payload, :jsonb
  end
end
