require "test_helper"

class ListingsControllerTest < ActionDispatch::IntegrationTest
  test "index is public and the root" do
    get root_path
    assert_response :success
    assert_select ".listing-card", text: /Brass Table Lamp/
  end

  test "active tab hides drafts, cancelled and ended-but-not-closed listings" do
    get listings_path
    body = response.body
    assert_includes body, "Brass Table Lamp"
    assert_not_includes body, "Hidden Draft Vase"
    assert_not_includes body, "Cancelled Clock"
    assert_not_includes body, "Expired Print Awaiting Close"
  end

  test "closed tab shows sold, unsold and finalizing listings" do
    order = create_order(title: "Sold Sculpture")
    get listings_path(tab: "closed")
    assert_includes response.body, "Sold Sculpture"
    assert_includes response.body, "Expired Print Awaiting Close"
    assert_select ".badge-finalizing", text: "Ended, finalizing"
    assert_not_includes response.body, "Brass Table Lamp"
    assert order
  end

  test "category filter" do
    get listings_path(category: categories(:books).slug)
    assert_includes response.body, "Rare Atlas"
    assert_not_includes response.body, "Brass Table Lamp"
    get listings_path(category: categories(:empty).slug)
    assert_select ".empty-state"
  end

  test "keyword search matches title and description and escapes % and _" do
    get listings_path(q: "atlas")
    assert_includes response.body, "Rare Atlas"
    assert_not_includes response.body, "Brass Table Lamp"
    get listings_path(q: "brass bulb")
    assert_select ".listing-card", count: 0
    get listings_path(q: "perfectly")
    assert_includes response.body, "Brass Table Lamp"
    get listings_path(q: "%")
    assert_select ".listing-card", count: 0
    get listings_path(q: "_")
    assert_select ".listing-card", count: 0
  end

  test "sorting" do
    get listings_path(sort: "price_desc")
    assert_operator response.body.index("Rare Atlas"), :<, response.body.index("Brass Table Lamp")
    get listings_path(sort: "price_asc")
    assert_operator response.body.index("Brass Table Lamp"), :<, response.body.index("Rare Atlas")
  end

  test "paginates 24 per page" do
    25.times { |i| create_listing(title: "Bulk #{i}", ends_at: 2.days.from_now + i.minutes) }
    get listings_path
    assert_select ".listing-card", count: 24
    assert_select "nav.pagy"
    get listings_path(page: 2)
    assert_select ".listing-card", count: 3
  end

  test "show renders the panel, masked history and a bid form for bidders" do
    listing = listings(:lamp)
    place_bid(listing, users(:alice), 1_000)
    sign_in_as(users(:bob))
    get listing_path(listing)
    assert_response :success
    assert_select "#panel_listing_#{listing.id}[data-high-bidder-id='#{users(:alice).id}']"
    assert_select "#panel_listing_#{listing.id}[data-min-next-bid-cents='1100']"
    assert_select "#history_listing_#{listing.id} td", text: "A***r"
    assert_not_includes response.body, "Alice Bidder"
    assert_select "form.bid-form input[name='amount'][value='11.00']"
    assert_select "meta[name='current-user-id'][content='#{users(:bob).id}']"
    assert_select "turbo-cable-stream-source"
  end

  test "show: reserve status without the amount, and description HTML is escaped" do
    listing = listings(:atlas)
    listing.update!(description: "<script>alert(1)</script>Line two")
    get listing_path(listing)
    assert_select ".badge-reserve-not-met", text: "Reserve not met"
    assert_select "#panel_listing_#{listing.id}[data-reserve-met='false']"
    assert_select "#panel_listing_#{listing.id}[data-status='active']"
    assert_not_includes response.body, "$200.00"
    assert_not_includes response.body, "<script>alert(1)</script>"
  end

  test "show: guests see sign in to bid, admins see no form" do
    get listing_path(listings(:lamp))
    assert_select "a", text: "Sign in to bid"
    assert_select "form.bid-form", count: 0

    sign_in_as(users(:admin))
    get listing_path(listings(:lamp))
    assert_select "form.bid-form", count: 0
    assert_includes response.body, "Admins can't bid."
  end

  test "show: ended listings show finalizing and no form" do
    sign_in_as(users(:alice))
    get listing_path(listings(:expired_print))
    assert_select "form.bid-form", count: 0
    assert_includes response.body, "Ended, finalizing"
  end

  test "drafts and cancelled listings are 404 for the public but visible to admins" do
    get listing_path(listings(:draft_vase))
    assert_response :not_found
    get listing_path(listings(:cancelled_clock))
    assert_response :not_found
    sign_in_as(users(:admin))
    get listing_path(listings(:draft_vase))
    assert_response :success
  end
end
