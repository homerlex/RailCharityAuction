class CreateShipments < ActiveRecord::Migration[8.1]
  def change
    create_table :shipments do |t|
      t.references :order, null: false, foreign_key: true, index: { unique: true }
      t.string :status, null: false, default: "pending"
      t.string :carrier
      t.string :tracking_number
      t.string :idempotency_key, null: false
      t.integer :key_generation, null: false, default: 1
      t.integer :attempts_count, null: false, default: 0
      t.integer :reconcile_count, null: false, default: 0
      t.text :last_error
      t.string :last_error_kind
      t.datetime :last_attempted_at
      t.datetime :requested_at
      t.datetime :shipped_at
      t.datetime :delivered_at
      t.datetime :address_updated_at
      t.string :simulate_scenario

      t.timestamps
    end
    add_index :shipments, :tracking_number, unique: true, where: "tracking_number IS NOT NULL"
    add_index :shipments, :idempotency_key, unique: true
    add_index :shipments, :status
    add_check_constraint :shipments,
      "status IN ('pending', 'requested', 'label_created', 'in_transit', 'delivered', 'failed', 'cancelled')",
      name: "shipments_status_check"
    add_check_constraint :shipments,
      "last_error_kind IS NULL OR last_error_kind IN ('timeout', 'transient', 'permanent', 'stuck')",
      name: "shipments_last_error_kind_check"
    add_check_constraint :shipments, "key_generation > 0", name: "shipments_key_generation_positive"

    create_table :shipment_attempts do |t|
      t.references :shipment, null: false, foreign_key: true
      t.integer :attempt_number, null: false
      t.string :idempotency_key, null: false
      t.string :outcome
      t.integer :duration_ms
      t.jsonb :response, null: false, default: {}
      t.text :error_message

      t.timestamps
    end
    add_index :shipment_attempts, [ :shipment_id, :attempt_number ], unique: true
    add_check_constraint :shipment_attempts,
      "outcome IS NULL OR outcome IN ('success', 'duplicate', 'timeout', 'transient_error', 'permanent_error', 'idempotency_conflict')",
      name: "shipment_attempts_outcome_check"
  end
end
