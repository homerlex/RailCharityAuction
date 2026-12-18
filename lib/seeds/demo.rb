require "faker"

module Seeds
  # Fills a development database with realistic demo data (plan §11.1). Used by bin/seed_demo,
  # `bin/rails demo:seed` and db/seeds.rb. Bids, closing, payments and refunds go through the real
  # services, so the data obeys the app's rules.
  class Demo
    class ProductionError < StandardError; end

    PASSWORD = "password".freeze
    ADMIN_EMAIL = "admin@demo.test".freeze
    EMAIL_DOMAIN = "@demo.test".freeze
    ONE_PAGE = 24 # Pagy page size: the "exactly one page" category always has this many active items.

    # [name, share of the flexible items, words for titles]. Home & Garden is fixed at ONE_PAGE active
    # items, Vintage Toys at a single item and Services is empty.
    CATEGORIES = [
      [ "Art & Collectibles", 25, %w[Painting Print Sculpture Lithograph Poster Sketch Etching Watercolor] ],
      [ "Experiences & Travel", 18, [ "Weekend Getaway", "Cooking Class", "Hot Air Balloon Ride", "Spa Day", "Wine Tour", "Sailing Trip" ] ],
      [ "Sports Memorabilia", 15, [ "Signed Jersey", "Signed Baseball", "Game-Worn Cap", "Signed Hockey Stick", "Courtside Tickets" ] ],
      [ "Home & Garden", :one_page, [ "Garden Bench", "Quilt", "Planter Set", "Copper Cookware", "Bird Bath", "Table Lamp" ] ],
      [ "Jewelry", 12, %w[Necklace Bracelet Ring Brooch Earrings Pendant Watch] ],
      [ "Electronics", 8, [ "Bluetooth Speaker", "Tablet", "Noise-Cancelling Headphones", "Smart Watch", "Camera" ] ],
      [ "Books & Signed Editions", 5, [ "Signed First Edition", "Rare Atlas", "Poetry Collection", "Illustrated Classic" ] ],
      [ "Wine & Dining", 3, [ "Vintage Bordeaux", "Chef's Table Dinner", "Champagne Case", "Tasting Menu for Two" ] ],
      [ "Vintage Toys", :single, [ "Tin Robot", "Wooden Train Set" ] ],
      [ "Services", :empty, [] ]
    ].freeze

    TEST_CARD = "4242424242424242".freeze
    DECLINE_CARD = "4000000000000002".freeze
    LOST_RESPONSE_CARD = "4000000000000259".freeze

    # Order outcomes, in the order they are given to sold listings (then mostly paid / awaiting).
    ORDER_PLAN = %i[
      awaiting_payment payment_failed payment_pending ship_pending ship_requested ship_label_created
      ship_in_transit ship_delivered ship_failed_permanent ship_failed_exhausted refunded ship_pending_flaky
      order_cancelled
    ].freeze

    attr_reader :counts

    def initialize(items: 200, users: 50, reset: false, seed: 1234, images: true, out: $stdout)
      @items = Integer(items)
      @user_count = Integer(users)
      @reset = reset
      @seed = Integer(seed)
      @images = images
      @out = out
    end

    def call
      raise ProductionError, "Seeds::Demo refuses to run in production." if Rails.env.production?
      raise ArgumentError, "items must be at least 50" if @items < 50
      raise ArgumentError, "users must be at least 5" if @user_count < 5

      started = Time.current
      @rng = Random.new(@seed)
      Faker::Config.random = Random.new(@seed)
      @ending_soon_ids = []

      reset! if @reset
      without_side_effects do
        create_users
        create_categories
        @photo_blobs = @images ? upload_photos : []
        create_listings
      end
      @ending_soon_ids.each do |id|
        Listings::CloseJob.set(wait_until: Listing.find(id).ends_at).perform_later(id)
      end
      print_summary(Time.current - started)
      self
    end

    private
      def say(text = "") = @out&.puts(text)

      # Emails and background jobs triggered while seeding are dropped, and live broadcasts are
      # silenced, so seeding doesn't flood the mailbox or the job queue.
      def without_side_effects(&block)
        previous = ActiveJob::Base.queue_adapter
        ActiveJob::Base.queue_adapter = ActiveJob::QueueAdapters::TestAdapter.new
        # Per-query debug logging (with verbose query logs in development) costs more than the inserts.
        Rails.logger.silence(Logger::INFO) { Listings::Broadcast.silence(&block) }
      ensure
        ActiveJob::Base.queue_adapter = previous
      end

      def reset!
        say "Removing existing auction data..."
        demo_users = User.where("email_address LIKE ?", "%#{EMAIL_DOMAIN}")
        ActiveRecord::Base.transaction do
          ShipmentAttempt.delete_all
          Shipment.delete_all
          PaymentAttempt.delete_all
          Order.delete_all
          Listing.update_all(high_bid_id: nil)
          Bid.delete_all
          ActiveStorage::Attachment.where(record_type: "Listing").delete_all
          Listing.delete_all
          Category.delete_all
          StubPaymentCharge.delete_all
          StubShippingRecord.delete_all
          Session.where(user_id: demo_users.select(:id)).delete_all
          ApiToken.where(user_id: demo_users.select(:id)).delete_all
          demo_users.delete_all
        end
        ActiveStorage::Blob.unattached.find_each(&:purge)
      end

      def create_users
        @admin = find_or_create_user(ADMIN_EMAIL, "Demo Admin", :admin)
        @bidders = (1..@user_count).map do |n|
          find_or_create_user("bidder#{n}#{EMAIL_DOMAIN}", Faker::Name.name, :bidder)
        end
        @power_bidders = @bidders.first(3)
      end

      def find_or_create_user(email, name, role)
        # Hash the shared demo password once: bcrypt per user would dominate seeding time.
        @password_digest ||= BCrypt::Password.create(PASSWORD)
        User.find_or_create_by!(email_address: email) do |user|
          user.name = name
          user.password_digest = @password_digest
          user.role = role
          user.must_change_password = false
        end
      end

      def create_categories
        @categories = CATEGORIES.each_with_index.map do |(name, share, words), index|
          category = Category.find_or_create_by!(name: name) do |c|
            c.position = index
            c.description = "Charity auction lots: #{name.downcase}."
          end
          { record: category, share: share, words: words }
        end
      end

      def upload_photos
        Dir[Rails.root.join("db/seeds/images/*.png")].sort.map do |path|
          ActiveStorage::Blob.create_and_upload!(io: File.open(path), filename: File.basename(path), content_type: "image/png")
        end
      end

      # ---- Listings -------------------------------------------------------------------------------

      def create_listings
        plan = plan_listings
        say "Creating #{plan.size} listings..."
        plan.each { |category, status| send("create_#{status}_listing", category) }
      end

      # Returns [[category_hash, status], ...] for @items listings.
      def plan_listings
        fixed = @categories.select { |c| c[:share].is_a?(Symbol) }
        weighted = @categories.select { |c| c[:share].is_a?(Integer) }
        one_page = fixed.find { |c| c[:share] == :one_page }
        single = fixed.find { |c| c[:share] == :single }

        flexible = @items - ONE_PAGE - 1
        sizes = apportion(flexible, weighted.map { |c| c[:share] })
        non_active = {
          sold: [ (@items * 0.10).round, ORDER_PLAN.size ].max,
          unsold: [ (@items * 0.06).round, 2 ].max,
          draft: [ (@items * 0.08).round, 1 ].max,
          cancelled: [ (@items * 0.06).round, 1 ].max
        }.flat_map { |status, n| [ status ] * n }

        # Non-active listings go to the smaller categories first, so Art & Collectibles keeps 3+ pages
        # of active items.
        slots = weighted.zip(sizes).flat_map { |category, n| [ category ] * n }
        art, others = slots.partition { |c| c == weighted.first }
        ordered_slots = others.shuffle(random: @rng) + art
        plan = ordered_slots.each_with_index.map { |category, i| [ category, non_active[i] || :active ] }
        plan += [ [ one_page, :active ] ] * ONE_PAGE
        plan << [ single, :active ]
        plan.shuffle(random: @rng)
      end

      # Largest-remainder split of total by weights.
      def apportion(total, weights)
        sum = weights.sum.to_f
        raw = weights.map { |w| total * w / sum }
        sizes = raw.map(&:floor)
        by_remainder = raw.each_with_index.sort_by { |r, i| [ sizes[i] - r, i ] }.map(&:last)
        (total - sizes.sum).times { |k| sizes[by_remainder[k]] += 1 }
        sizes
      end

      def listing_attributes(category)
        word = category[:words].sample(random: @rng)
        starting = starting_price_cents
        {
          title: "#{Faker::Adjective.positive.capitalize} #{word}".truncate(120),
          description: [ Faker::Lorem.paragraph(sentence_count: 3), "#{word} donated by #{Faker::Company.name}.",
                         Faker::Lorem.paragraph(sentence_count: 2) ].join("\n\n"),
          category: category[:record], created_by: @admin, starting_price_cents: starting,
          min_increment_cents: [ 100, 200, 500, 1_000, 2_500, 5_000 ].select { |i| i <= [ starting, 100 ].max * 2 }.sample(random: @rng) || 100,
          reserve_price_cents: (@rng.rand < 0.2 ? starting * (2 + @rng.rand(3)) : nil)
        }
      end

      # $5 to $5,000, skewed low.
      def starting_price_cents = ((5 + (4_995 * (@rng.rand**3))).round * 100)

      def attach_photos(listing)
        return if @photo_blobs.empty?

        listing.photos.attach(@photo_blobs.sample(1 + @rng.rand(4), random: @rng))
      end

      def active_ends_at
        r = @rng.rand
        if @ending_soon_ids.size < 3 then 2.minutes.from_now + @ending_soon_ids.size.seconds
        elsif r < 0.12 then (5 + @rng.rand(55)).minutes.from_now
        elsif r < 0.30 then (1 + @rng.rand(10)).hours.from_now
        else (1 + @rng.rand(14)).days.from_now + @rng.rand(24).hours
        end
      end

      def create_active_listing(category)
        ends_at = active_ends_at
        listing = Listing.create!(listing_attributes(category).merge(status: "active", ends_at: ends_at,
                                                                      published_at: (1 + @rng.rand(72)).hours.ago))
        @ending_soon_ids << listing.id if ends_at < 3.minutes.from_now
        attach_photos(listing)
        bid_count(listing).times { place_bid(listing) }
      end

      def create_draft_listing(category)
        listing = Listing.create!(listing_attributes(category).merge(ends_at: (3 + @rng.rand(14)).days.from_now))
        attach_photos(listing)
      end

      def create_cancelled_listing(category)
        listing = Listing.create!(listing_attributes(category).merge(ends_at: (3 + @rng.rand(14)).days.from_now))
        attach_photos(listing)
        listing.transition_to!(:cancelled, closed_at: Time.current)
      end

      def create_sold_listing(category) = create_closed_listing(category, sell: true)
      def create_unsold_listing(category) = create_closed_listing(category, sell: false)

      # Built in the past with bids in time order, then closed by the real Listings::Close.
      def create_closed_listing(category, sell:)
        @unsold_toggle = !@unsold_toggle unless sell
        attrs = listing_attributes(category)
        attrs[:reserve_price_cents] = nil if sell
        ends_at = (1 + @rng.rand(20)).days.ago
        listing = Listing.new(attrs.merge(status: "active", ends_at: ends_at, published_at: ends_at - 7.days))
        listing.save!(validate: false)
        attach_photos(listing)

        bids = sell ? 1 + @rng.rand(12) : (@unsold_toggle ? 0 : 1 + @rng.rand(4))
        insert_past_bids(listing, bids) if bids.positive?
        if !sell && bids.positive?
          # Reserve set above the final price, so the listing closes unsold with the high bid kept.
          listing.update_columns(reserve_price_cents: listing.current_price_cents + listing.min_increment_cents * 3)
        end
        Listings::Close.call(listing)
        create_order_outcome(listing.reload.order) if listing.sold?
      end

      def insert_past_bids(listing, count)
        start = listing.ends_at - 6.days
        amount = listing.starting_price_cents
        previous = nil
        rows = (0...count).map do |i|
          bidder = (@bidders - [ previous ]).sample(random: @rng)
          previous = bidder
          amount += listing.min_increment_cents * @rng.rand(3) if i.positive?
          amount += listing.min_increment_cents if i.positive?
          at = start + (i + 1) * (6.days / (count + 1))
          { listing_id: listing.id, user_id: bidder.id, amount_cents: amount, created_at: at, updated_at: at }
        end
        Bid.insert_all!(rows)
        high = listing.bids.order(amount_cents: :desc).first
        listing.update_columns(current_price_cents: high.amount_cents, high_bid_id: high.id, bids_count: count)
      end

      def bid_count(listing)
        return 0 if listing.ends_at < 3.minutes.from_now && @rng.rand < 0.5

        r = @rng.rand
        if r < 0.35 then 0
        elsif r < 0.85 then 1 + @rng.rand(3)
        elsif r < 0.95 then 4 + @rng.rand(10)
        else 20 + @rng.rand(21)
        end
      end

      def place_bid(listing)
        listing.reload
        high_user_id = listing.high_bid&.user_id
        pool = @rng.rand < 0.4 ? @power_bidders : @bidders
        bidder = (pool.reject { |u| u.id == high_user_id }).sample(random: @rng)
        amount = listing.minimum_next_bid_cents + listing.min_increment_cents * @rng.rand(3)
        Bids::Place.call(listing: listing, user: bidder, amount_cents: amount)
      rescue Bids::Place::Error
        nil
      end

      # ---- Orders, payments, shipments --------------------------------------------------------------

      def create_order_outcome(order)
        @order_index = (@order_index || -1) + 1
        outcome = ORDER_PLAN[@order_index] || %i[ship_delivered ship_pending ship_label_created awaiting_payment].sample(random: @rng)

        case outcome
        when :awaiting_payment then nil
        when :order_cancelled then Orders::Cancel.call(order)
        when :payment_failed then charge(order, DECLINE_CARD)
        when :payment_pending then charge(order, LOST_RESPONSE_CARD) # settled later by Payments::ReconcileJob
        when :refunded
          charge(order, TEST_CARD)
          Orders::Refund.call(order.reload, by: @admin, note: "Demo: item damaged in storage, refunded by card.")
        else
          charge(order, TEST_CARD)
          advance_shipment(order.reload.shipment, outcome)
        end
      end

      def charge(order, card)
        Payments::Charge.call(order: order, source_token: card, form_token: SecureRandom.uuid, address: demo_address(order.user))
      end

      def demo_address(user)
        {
          ship_name: user.name, ship_line1: Faker::Address.street_address, ship_line2: (@rng.rand < 0.3 ? Faker::Address.secondary_address : nil),
          ship_city: Faker::Address.city, ship_region: Faker::Address.state_abbr, ship_postal_code: Faker::Address.zip_code,
          ship_country: Rails.configuration.x.shipping.allowed_countries.first
        }
      end

      def advance_shipment(shipment, outcome)
        case outcome
        when :ship_pending then nil
        when :ship_pending_flaky then shipment.update!(simulate_scenario: "flaky:2")
        when :ship_requested then shipment.request!
        when :ship_failed_permanent
          shipment.request!(at: 2.hours.ago)
          log_attempt(shipment, :permanent_error, "invalid_address: the provider rejected the address")
          shipment.mark_failed!(message: "invalid_address: the provider rejected the address", kind: :permanent)
        when :ship_failed_exhausted
          shipment.request!(at: 3.hours.ago)
          shipment.update!(simulate_scenario: "timeout_after_commit")
          Rails.configuration.x.shipping.retry_attempts.times { log_attempt(shipment, :timeout, "shipping provider timed out") }
          shipment.mark_failed!(message: "shipping provider timed out", kind: :timeout)
        else
          shipment.request!(at: 2.days.ago)
          log_attempt(shipment, :success, nil)
          shipment.label_created!(tracking_number: "STUB#{SecureRandom.alphanumeric(14).upcase}", carrier: %w[USPS UPS FedEx].sample(random: @rng))
          shipment.mark_in_transit!(at: 1.day.ago) if %i[ship_in_transit ship_delivered].include?(outcome)
          Shipping::Deliver.call(shipment) if outcome == :ship_delivered
        end
      end

      def log_attempt(shipment, outcome, error)
        attempt = shipment.record_attempt!
        attempt.update!(outcome: outcome, duration_ms: 50 + @rng.rand(900), error_message: error,
                        response: error ? { "error" => error } : { "demo" => true })
      end

      # ---- Output -----------------------------------------------------------------------------------

      def print_summary(seconds)
        limit = Pagy::DEFAULT[:limit]
        @counts = {
          listings: Listing.group(:status).count,
          orders: Order.group(:status).count,
          shipments: Shipment.group(:status).count
        }
        say
        say format("%-26s %8s %8s", "Category", "Active", "Pages")
        @categories.each do |c|
          active = Listing.open_for_bidding.where(category: c[:record]).count
          say format("%-26s %8d %8d", c[:record].name, active, (active.to_f / limit).ceil)
        end
        all_active = Listing.open_for_bidding.count
        say format("%-26s %8d %8d", "All categories", all_active, (all_active.to_f / limit).ceil)
        { "Listings by status" => @counts[:listings], "Orders by status" => @counts[:orders],
          "Shipments by status" => @counts[:shipments] }.each do |title, data|
          say
          say title
          data.sort.each { |status, n| say format("  %-22s %6d", status, n) }
        end
        say
        say "Demo logins (password: #{PASSWORD}):"
        say "  admin:   #{ADMIN_EMAIL}"
        say "  bidders: bidder1#{EMAIL_DOMAIN} ... bidder#{@user_count}#{EMAIL_DOMAIN} (power bidders: 1-3)"
        say format("Done in %.1fs.", seconds)
      end
  end
end
