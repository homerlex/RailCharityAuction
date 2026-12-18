class CreateOrders < ActiveRecord::Migration[8.1]
  def change
    create_table :orders do |t|
      t.references :listing, null: false, foreign_key: true, index: { unique: true }
      t.references :user, null: false, foreign_key: true
      t.integer :amount_cents, null: false
      t.integer :shipping_cents, null: false, default: 0
      t.integer :total_cents, null: false
      t.string :status, null: false, default: "awaiting_payment"

      t.string :ship_name
      t.string :ship_line1
      t.string :ship_line2
      t.string :ship_city
      t.string :ship_region
      t.string :ship_postal_code
      t.string :ship_country

      t.datetime :paid_at
      t.string :payment_reference
      t.datetime :payment_due_at
      t.datetime :refunded_at
      t.text :refund_note
      t.references :refunded_by, foreign_key: { to_table: :users }

      t.timestamps
    end
    add_index :orders, :status
    add_check_constraint :orders,
      "status IN ('awaiting_payment', 'payment_pending', 'paid', 'fulfilled', 'payment_failed', 'cancelled', 'refunded')",
      name: "orders_status_check"
    add_check_constraint :orders, "amount_cents > 0", name: "orders_amount_positive"
    add_check_constraint :orders, "shipping_cents >= 0", name: "orders_shipping_non_negative"
    add_check_constraint :orders, "total_cents = amount_cents + shipping_cents", name: "orders_total_matches"
  end
end
