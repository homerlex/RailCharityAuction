class CreateListings < ActiveRecord::Migration[8.1]
  def change
    create_table :listings do |t|
      t.string :title, null: false
      t.text :description, null: false
      t.references :category, null: false, foreign_key: true
      t.references :created_by, null: false, foreign_key: { to_table: :users }
      t.integer :starting_price_cents, null: false
      t.integer :min_increment_cents, null: false, default: 100
      t.integer :reserve_price_cents
      t.integer :current_price_cents, null: false
      t.integer :bids_count, null: false, default: 0
      t.datetime :ends_at, null: false
      t.datetime :published_at
      t.datetime :closed_at
      t.string :status, null: false, default: "draft"
      t.bigint :high_bid_id

      t.timestamps
    end
    add_index :listings, [ :status, :ends_at ]
    add_index :listings, :high_bid_id
    add_check_constraint :listings, "status IN ('draft', 'active', 'sold', 'unsold', 'cancelled')", name: "listings_status_check"
    add_check_constraint :listings, "starting_price_cents > 0", name: "listings_starting_price_positive"
    add_check_constraint :listings, "min_increment_cents > 0", name: "listings_min_increment_positive"
    add_check_constraint :listings, "current_price_cents >= starting_price_cents", name: "listings_current_price_at_least_starting"
    add_check_constraint :listings, "reserve_price_cents IS NULL OR reserve_price_cents >= starting_price_cents", name: "listings_reserve_at_least_starting"
    add_check_constraint :listings, "bids_count >= 0", name: "listings_bids_count_non_negative"
  end
end
