# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_18_200000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "api_tokens", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "name", null: false
    t.string "token_digest", null: false
    t.datetime "last_used_at"
    t.datetime "expires_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_api_tokens_on_token_digest", unique: true
    t.index ["user_id"], name: "index_api_tokens_on_user_id"
  end

  create_table "bids", force: :cascade do |t|
    t.bigint "listing_id", null: false
    t.bigint "user_id", null: false
    t.bigint "amount_cents", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["listing_id", "amount_cents"], name: "index_bids_on_listing_id_and_amount_cents", unique: true
    t.index ["user_id"], name: "index_bids_on_user_id"
    t.check_constraint "amount_cents > 0", name: "bids_amount_positive"
  end

  create_table "categories", force: :cascade do |t|
    t.string "name", null: false
    t.string "slug", null: false
    t.text "description"
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_categories_on_name", unique: true
    t.index ["slug"], name: "index_categories_on_slug", unique: true
  end

  create_table "listings", force: :cascade do |t|
    t.string "title", null: false
    t.text "description", null: false
    t.bigint "category_id", null: false
    t.bigint "created_by_id", null: false
    t.bigint "starting_price_cents", null: false
    t.bigint "min_increment_cents", default: 100, null: false
    t.bigint "reserve_price_cents"
    t.bigint "current_price_cents", null: false
    t.integer "bids_count", default: 0, null: false
    t.datetime "ends_at", null: false
    t.datetime "published_at"
    t.datetime "closed_at"
    t.string "status", default: "draft", null: false
    t.bigint "high_bid_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["category_id"], name: "index_listings_on_category_id"
    t.index ["created_by_id"], name: "index_listings_on_created_by_id"
    t.index ["high_bid_id"], name: "index_listings_on_high_bid_id"
    t.index ["status", "ends_at"], name: "index_listings_on_status_and_ends_at"
    t.check_constraint "bids_count >= 0", name: "listings_bids_count_non_negative"
    t.check_constraint "current_price_cents >= starting_price_cents", name: "listings_current_price_at_least_starting"
    t.check_constraint "min_increment_cents > 0", name: "listings_min_increment_positive"
    t.check_constraint "reserve_price_cents IS NULL OR reserve_price_cents >= starting_price_cents", name: "listings_reserve_at_least_starting"
    t.check_constraint "starting_price_cents > 0", name: "listings_starting_price_positive"
    t.check_constraint "status::text = ANY (ARRAY['draft'::character varying, 'active'::character varying, 'sold'::character varying, 'unsold'::character varying, 'cancelled'::character varying]::text[])", name: "listings_status_check"
  end

  create_table "orders", force: :cascade do |t|
    t.bigint "listing_id", null: false
    t.bigint "user_id", null: false
    t.bigint "amount_cents", null: false
    t.bigint "shipping_cents", default: 0, null: false
    t.bigint "total_cents", null: false
    t.string "status", default: "awaiting_payment", null: false
    t.string "ship_name"
    t.string "ship_line1"
    t.string "ship_line2"
    t.string "ship_city"
    t.string "ship_region"
    t.string "ship_postal_code"
    t.string "ship_country"
    t.datetime "paid_at"
    t.string "payment_reference"
    t.datetime "payment_due_at"
    t.datetime "refunded_at"
    t.text "refund_note"
    t.bigint "refunded_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["listing_id"], name: "index_orders_on_listing_id", unique: true
    t.index ["refunded_by_id"], name: "index_orders_on_refunded_by_id"
    t.index ["status"], name: "index_orders_on_status"
    t.index ["user_id"], name: "index_orders_on_user_id"
    t.check_constraint "amount_cents > 0", name: "orders_amount_positive"
    t.check_constraint "shipping_cents >= 0", name: "orders_shipping_non_negative"
    t.check_constraint "status::text = ANY (ARRAY['awaiting_payment'::character varying, 'payment_pending'::character varying, 'paid'::character varying, 'fulfilled'::character varying, 'payment_failed'::character varying, 'cancelled'::character varying, 'refunded'::character varying]::text[])", name: "orders_status_check"
    t.check_constraint "total_cents = (amount_cents + shipping_cents)", name: "orders_total_matches"
  end

  create_table "payment_attempts", force: :cascade do |t|
    t.bigint "order_id", null: false
    t.string "idempotency_key", null: false
    t.string "form_token", null: false
    t.string "source_fingerprint", null: false
    t.bigint "amount_cents", null: false
    t.string "status", default: "pending", null: false
    t.string "gateway_reference"
    t.string "error_code"
    t.string "error_message"
    t.jsonb "response", default: {}, null: false
    t.integer "reconcile_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["form_token"], name: "index_payment_attempts_on_form_token", unique: true
    t.index ["idempotency_key"], name: "index_payment_attempts_on_idempotency_key", unique: true
    t.index ["order_id"], name: "index_payment_attempts_on_order_id"
    t.index ["status", "updated_at"], name: "index_payment_attempts_on_status_and_updated_at"
    t.check_constraint "amount_cents > 0", name: "payment_attempts_amount_positive"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'succeeded'::character varying, 'declined'::character varying, 'unknown'::character varying, 'not_charged'::character varying]::text[])", name: "payment_attempts_status_check"
  end

  create_table "sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "shipment_attempts", force: :cascade do |t|
    t.bigint "shipment_id", null: false
    t.integer "attempt_number", null: false
    t.string "idempotency_key", null: false
    t.string "outcome"
    t.integer "duration_ms"
    t.jsonb "response", default: {}, null: false
    t.text "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["shipment_id", "attempt_number"], name: "index_shipment_attempts_on_shipment_id_and_attempt_number", unique: true
    t.index ["shipment_id"], name: "index_shipment_attempts_on_shipment_id"
    t.check_constraint "outcome IS NULL OR (outcome::text = ANY (ARRAY['success'::character varying, 'duplicate'::character varying, 'timeout'::character varying, 'transient_error'::character varying, 'permanent_error'::character varying, 'idempotency_conflict'::character varying]::text[]))", name: "shipment_attempts_outcome_check"
  end

  create_table "shipments", force: :cascade do |t|
    t.bigint "order_id", null: false
    t.string "status", default: "pending", null: false
    t.string "carrier"
    t.string "tracking_number"
    t.string "idempotency_key", null: false
    t.integer "key_generation", default: 1, null: false
    t.integer "attempts_count", default: 0, null: false
    t.integer "reconcile_count", default: 0, null: false
    t.text "last_error"
    t.string "last_error_kind"
    t.datetime "last_attempted_at"
    t.datetime "requested_at"
    t.datetime "shipped_at"
    t.datetime "delivered_at"
    t.datetime "address_updated_at"
    t.string "simulate_scenario"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "request_payload"
    t.index ["idempotency_key"], name: "index_shipments_on_idempotency_key", unique: true
    t.index ["order_id"], name: "index_shipments_on_order_id", unique: true
    t.index ["status"], name: "index_shipments_on_status"
    t.index ["tracking_number"], name: "index_shipments_on_tracking_number", unique: true, where: "(tracking_number IS NOT NULL)"
    t.check_constraint "key_generation > 0", name: "shipments_key_generation_positive"
    t.check_constraint "last_error_kind IS NULL OR (last_error_kind::text = ANY (ARRAY['timeout'::character varying, 'transient'::character varying, 'permanent'::character varying, 'stuck'::character varying]::text[]))", name: "shipments_last_error_kind_check"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'requested'::character varying, 'label_created'::character varying, 'in_transit'::character varying, 'delivered'::character varying, 'failed'::character varying, 'cancelled'::character varying]::text[])", name: "shipments_status_check"
  end

  create_table "stub_payment_charges", force: :cascade do |t|
    t.string "idempotency_key", null: false
    t.string "request_fingerprint", null: false
    t.string "outcome", null: false
    t.string "reference"
    t.string "error_code"
    t.bigint "amount_cents", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["idempotency_key"], name: "index_stub_payment_charges_on_idempotency_key", unique: true
  end

  create_table "stub_shipping_records", force: :cascade do |t|
    t.string "idempotency_key", null: false
    t.string "request_fingerprint", null: false
    t.string "tracking_number"
    t.string "carrier"
    t.integer "call_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["idempotency_key"], name: "index_stub_shipping_records_on_idempotency_key", unique: true
  end

  create_table "users", force: :cascade do |t|
    t.string "name", null: false
    t.string "email_address", null: false
    t.string "password_digest", null: false
    t.string "role", default: "bidder", null: false
    t.boolean "must_change_password", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
    t.index ["role"], name: "index_users_on_role"
    t.check_constraint "role::text = ANY (ARRAY['bidder'::character varying, 'admin'::character varying]::text[])", name: "users_role_check"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "api_tokens", "users"
  add_foreign_key "bids", "listings"
  add_foreign_key "bids", "users"
  add_foreign_key "listings", "bids", column: "high_bid_id"
  add_foreign_key "listings", "categories"
  add_foreign_key "listings", "users", column: "created_by_id"
  add_foreign_key "orders", "listings"
  add_foreign_key "orders", "users"
  add_foreign_key "orders", "users", column: "refunded_by_id"
  add_foreign_key "payment_attempts", "orders"
  add_foreign_key "sessions", "users"
  add_foreign_key "shipment_attempts", "shipments"
  add_foreign_key "shipments", "orders"
end
