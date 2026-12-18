require "application_system_test_case"

class SignUpAndBidTest < ApplicationSystemTestCase
  test "a bidder signs up, browses and bids" do
    visit root_path
    click_on "Sign up"
    fill_in "Name", with: "Sam Signup"
    fill_in "Email", with: "sam@example.com"
    fill_in "Password", with: "password123"
    fill_in "Repeat password", with: "password123"
    click_button "Sign up"
    assert_text "Welcome, Sam Signup"

    click_on "Brass Table Lamp"
    assert_selector "[data-testid=current-price]", text: "$10.00"
    fill_in "Your bid (USD)", with: "15"
    click_on "Place bid"
    assert_text "Your bid of $15.00 was placed"
    assert_selector "[data-testid=current-price]", text: "$15.00"
    assert_selector "[data-testid=bid-count]", text: "1"
    assert_text "You're the high bidder"
  end

  test "two sessions: live update, per-viewer banners, typed text survives the broadcast" do
    listing = listings(:lamp)
    sign_in(users(:alice))
    visit listing_path(listing)
    fill_in "Your bid (USD)", with: "12"
    click_on "Place bid"
    assert_text "You're the high bidder"

    using_session(:bob) do
      sign_in(users(:bob))
      visit listing_path(listing)
      assert_selector "[data-testid=current-price]", text: "$12.00"
      fill_in "Your bid (USD)", with: "77.77"
    end

    # Someone else bids: Bob's open page updates live.
    other = create_user(name: "Carol Cable")
    place_bid(listing, other, 1_500)

    using_session(:bob) do
      assert_selector "[data-testid=current-price]", text: "$15.00"
      assert_selector "[data-testid=bid-count]", text: "2"
      assert_equal "77.77", find_field("Your bid (USD)").value, "typed text survives the broadcast"
      assert_text "Minimum bid: $16.00"
      assert_no_text "You're the high bidder"
      click_on "Place bid"
      assert_text "You're the high bidder"
    end

    assert_selector "[data-testid=current-price]", text: "$77.77"
    assert_text "You've been outbid"
  end

  test "the high bidder can raise their bid until the reserve is met" do
    listing = listings(:atlas) # starts at $50, reserve $200
    sign_in(users(:alice))
    visit listing_path(listing)
    fill_in "Your bid (USD)", with: "60"
    click_on "Place bid"
    assert_text "the reserve isn't met yet"

    fill_in "Your bid (USD)", with: "200"
    click_on "Place bid"
    assert_selector "[data-testid=current-price]", text: "$200.00"
    assert_selector ".badge-reserve-met", text: "Reserve met"
    assert_selector ".bid-banner", text: "You're the high bidder"
    assert_no_text "the reserve isn't met yet"

    fill_in "Your bid (USD)", with: "250"
    click_on "Place bid"
    assert_text "You're already the high bidder."
  end

  test "the countdown reaching zero hides the bid form" do
    listing = create_listing(ends_at: 4.seconds.from_now)
    sign_in(users(:alice))
    visit listing_path(listing)
    assert_selector "form.bid-form"
    using_wait_time(10) do
      assert_no_selector "form.bid-form"
      assert_text "Ended, finalizing"
    end
  end

  test "when the auction ends, the high bidder under the reserve is no longer asked to raise their bid" do
    listing = create_listing(ends_at: 10.seconds.from_now, starting_price_cents: 1_000, reserve_price_cents: 5_000)
    place_bid(listing, users(:alice), 1_500)
    sign_in(users(:alice))
    visit listing_path(listing)
    assert_selector ".bid-banner-reserve", text: "Raise your bid"

    using_wait_time(15) do
      assert_selector ".bid-banner-ended", text: "The auction has ended without meeting the reserve."
    end
    assert_no_text "Raise your bid"
    assert_no_selector "form.bid-form"

    # The browser's countdown can reach zero up to a second before ends_at; close as of just after it.
    travel_to(listing.ends_at + 1.second) { Listings::Close.call(listing) } # broadcasts the closed panel
    assert_selector ".bid-banner-ended", text: "ended without meeting the reserve, so there is no winner"
    assert_no_text "Raise your bid"
  end

  test "after a sale the winner and the other bidders see the outcome" do
    listing = create_listing(ends_at: 1.hour.from_now)
    place_bid(listing, users(:bob), 1_000)
    place_bid(listing, users(:alice), 1_200)
    travel_to(listing.ends_at + 1.second) { Listings::Close.call(listing) }

    sign_in(users(:alice))
    visit listing_path(listing)
    assert_selector ".bid-banner-winning", text: "You won this auction!"
    click_on "Sign out"

    sign_in(users(:bob))
    visit listing_path(listing)
    assert_selector ".bid-banner-outbid", text: "This auction has ended. You didn't win."
  end

  test "a bidder watching an auction that gets cancelled is told so" do
    # Bidders can't open a cancelled listing, so this reaches only people already on the page.
    listing = create_listing(ends_at: 1.hour.from_now)
    place_bid(listing, users(:alice), 1_000)
    sign_in(users(:alice))
    visit listing_path(listing)
    assert_selector ".bid-banner-winning", text: "You're the high bidder"

    Listings::Cancel.call(listing) # broadcasts the cancelled panel
    assert_selector ".bid-banner-ended", text: "This auction was cancelled."
    assert_no_text "You're the high bidder"
    assert_no_selector "form.bid-form"
  end

  test "guests are asked to sign in to bid" do
    visit listing_path(listings(:lamp))
    click_on "Sign in to bid"
    assert_selector "h1", text: "Sign in"
  end
end
