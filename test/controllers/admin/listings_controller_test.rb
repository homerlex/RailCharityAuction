require "test_helper"

class Admin::ListingsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as(users(:admin)) }

  def listing_params(**overrides)
    { title: "Signed Guitar", description: "Signed by the band.", category_id: categories(:art).id,
      starting_price: "100", min_increment: "5", reserve_price: "", ends_at: 5.days.from_now.strftime("%Y-%m-%dT%H:%M") }.merge(overrides)
  end

  test "index filters by status and category, and shows full names on the detail page" do
    get admin_listings_path(status: "draft")
    assert_includes response.body, "Hidden Draft Vase"
    assert_not_includes response.body, "Brass Table Lamp"
    get admin_listings_path(category_id: categories(:books).id)
    assert_includes response.body, "Rare Atlas"
    place_bid(listings(:lamp), users(:alice), 1_000)
    get admin_listing_path(listings(:lamp))
    assert_includes response.body, "Alice Bidder"
  end

  test "creates a draft with a photo" do
    photo = fixture_file_upload("photo.png", "image/png")
    assert_difference("Listing.count") do
      post admin_listings_path, params: { listing: listing_params(photos: [ photo ]) }
    end
    listing = Listing.last
    assert_redirected_to admin_listing_path(listing)
    assert_predicate listing, :draft?
    assert_equal 10_000, listing.starting_price_cents
    assert_equal 500, listing.min_increment_cents
    assert_equal users(:admin), listing.created_by
    assert_equal 1, listing.photos.count
  end

  test "rejects bad photos: wrong type, and too many" do
    text = fixture_file_upload("notes.txt", "text/plain")
    assert_no_difference("Listing.count") { post admin_listings_path, params: { listing: listing_params(photos: [ text ]) } }
    assert_response :unprocessable_entity
    assert_select ".flash-alert", /JPEG, PNG or WebP/

    photos = Array.new(11) { fixture_file_upload("photo.png", "image/png") }
    assert_no_difference("Listing.count") { post admin_listings_path, params: { listing: listing_params(photos: photos) } }
    assert_select ".flash-alert", /more than 10/
  end

  test "rejects a photo that is too large" do
    listing = listings(:lamp)
    big = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("x"), filename: "big.png", content_type: "image/png")
    big.update_column(:byte_size, 11.megabytes)
    listing.photos = [ big.signed_id ]
    assert_not listing.valid?
  end

  test "validation errors re-render the form" do
    post admin_listings_path, params: { listing: listing_params(title: "", starting_price: "abc") }
    assert_response :unprocessable_entity
  end

  test "publish, cancel and delete drafts" do
    draft = listings(:draft_vase)
    post publish_admin_listing_path(draft)
    assert_predicate draft.reload, :active?
    post publish_admin_listing_path(draft)
    assert_match "Only draft", flash[:alert]
    post cancel_admin_listing_path(draft)
    assert_predicate draft.reload, :cancelled?
    post cancel_admin_listing_path(draft)
    assert flash[:alert]

    new_draft = create_listing(status: :draft)
    delete admin_listing_path(new_draft)
    assert_not Listing.exists?(new_draft.id)
    delete admin_listing_path(listings(:lamp))
    assert Listing.exists?(listings(:lamp).id)
  end

  test "editing rules: price fields locked once bids exist, ends_at only later" do
    listing = listings(:lamp)
    patch admin_listing_path(listing), params: { listing: { starting_price: "20" } }
    assert_equal 2_000, listing.reload.current_price_cents, "no bids: starting price syncs current price"

    place_bid(listing, users(:alice), 2_000)
    get edit_admin_listing_path(listing)
    assert_select "input[name='listing[starting_price]'][disabled]"
    patch admin_listing_path(listing), params: { listing: { starting_price: "1" } }
    assert_response :unprocessable_entity
    patch admin_listing_path(listing), params: { listing: { ends_at: 1.day.from_now.strftime("%Y-%m-%dT%H:%M") } }
    assert_response :unprocessable_entity
    later = (listing.reload.ends_at + 2.days).in_time_zone.strftime("%Y-%m-%dT%H:%M")
    assert_enqueued_with(job: Listings::CloseJob) do
      patch admin_listing_path(listing), params: { listing: { ends_at: later, title: "Brass Lamp (restored)" } }
    end
    assert_redirected_to admin_listing_path(listing)
    assert_equal "Brass Lamp (restored)", listing.reload.title
  end

  test "photos can be added and removed on edit" do
    listing = listings(:lamp)
    patch admin_listing_path(listing), params: { listing: { photos: [ fixture_file_upload("photo.png", "image/png") ] } }
    assert_equal 1, listing.reload.photos.count
    photo_id = listing.photos.first.id
    patch admin_listing_path(listing), params: { listing: { title: listing.title }, remove_photo_ids: [ photo_id ] }
    assert_equal 0, listing.reload.photos.count
  end

  test "closed and cancelled listings can't be edited" do
    get edit_admin_listing_path(listings(:cancelled_clock))
    assert_redirected_to admin_listing_path(listings(:cancelled_clock))
    patch admin_listing_path(listings(:cancelled_clock)), params: { listing: { title: "X" } }
    assert_not_equal "X", listings(:cancelled_clock).reload.title
  end
end
