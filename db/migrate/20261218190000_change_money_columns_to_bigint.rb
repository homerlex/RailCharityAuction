# Money columns were 32-bit integers, so an order total (bid + shipping) could overflow at about
# $21.4 million. The configured maximum bid (config.x.auctions.max_bid_cents) is the business limit;
# bigint makes sure the database is never the thing that fails.
class ChangeMoneyColumnsToBigint < ActiveRecord::Migration[8.1]
  COLUMNS = {
    bids: %i[amount_cents],
    listings: %i[starting_price_cents min_increment_cents reserve_price_cents current_price_cents],
    orders: %i[amount_cents shipping_cents total_cents],
    payment_attempts: %i[amount_cents],
    stub_payment_charges: %i[amount_cents]
  }.freeze

  def up
    COLUMNS.each { |table, columns| columns.each { |column| change_column table, column, :bigint } }
  end

  def down
    COLUMNS.each { |table, columns| columns.each { |column| change_column table, column, :integer } }
  end
end
