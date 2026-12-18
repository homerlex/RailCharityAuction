class CreatePaymentAttempts < ActiveRecord::Migration[8.1]
  def change
    create_table :payment_attempts do |t|
      t.references :order, null: false, foreign_key: true
      t.string :idempotency_key, null: false
      t.string :form_token, null: false
      t.string :source_fingerprint, null: false
      t.integer :amount_cents, null: false
      t.string :status, null: false, default: "pending"
      t.string :gateway_reference
      t.string :error_code
      t.string :error_message
      t.jsonb :response, null: false, default: {}
      t.integer :reconcile_count, null: false, default: 0

      t.timestamps
    end
    add_index :payment_attempts, :idempotency_key, unique: true
    add_index :payment_attempts, :form_token, unique: true
    add_index :payment_attempts, [ :status, :updated_at ]
    add_check_constraint :payment_attempts,
      "status IN ('pending', 'succeeded', 'declined', 'unknown', 'not_charged')",
      name: "payment_attempts_status_check"
    add_check_constraint :payment_attempts, "amount_cents > 0", name: "payment_attempts_amount_positive"
  end
end
