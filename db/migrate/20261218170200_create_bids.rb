class CreateBids < ActiveRecord::Migration[8.1]
  def change
    create_table :bids do |t|
      t.references :listing, null: false, foreign_key: true, index: false
      t.references :user, null: false, foreign_key: true
      t.integer :amount_cents, null: false

      t.timestamps
    end
    # Also serves "highest bid" lookups (Postgres scans it backwards).
    add_index :bids, [ :listing_id, :amount_cents ], unique: true
    add_check_constraint :bids, "amount_cents > 0", name: "bids_amount_positive"
    add_foreign_key :listings, :bids, column: :high_bid_id
  end
end
