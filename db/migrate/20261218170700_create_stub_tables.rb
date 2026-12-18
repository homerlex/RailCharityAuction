# These tables play the remote payment gateway's and shipping provider's own databases,
# so idempotency and lost responses can be observed and tested. Stub-only.
class CreateStubTables < ActiveRecord::Migration[8.1]
  def change
    create_table :stub_payment_charges do |t|
      t.string :idempotency_key, null: false
      t.string :request_fingerprint, null: false
      t.string :outcome, null: false
      t.string :reference
      t.string :error_code
      t.integer :amount_cents, null: false

      t.timestamps
    end
    add_index :stub_payment_charges, :idempotency_key, unique: true

    create_table :stub_shipping_records do |t|
      t.string :idempotency_key, null: false
      t.string :request_fingerprint, null: false
      # Every call is recorded under its key; a label exists only once a call succeeded.
      t.string :tracking_number
      t.string :carrier
      t.integer :call_count, null: false, default: 0

      t.timestamps
    end
    add_index :stub_shipping_records, :idempotency_key, unique: true
  end
end
