module Admin
  class ListingsController < BaseController
    before_action :set_listing, only: %i[show edit update destroy publish cancel]

    def index
      scope = Listing.includes(:category, :high_bid).order(created_at: :desc, id: :desc)
      scope = scope.where(status: params[:status]) if Listing.statuses.key?(params[:status])
      scope = scope.where(category_id: params[:category_id]) if params[:category_id].present?
      scope = scope.search(params[:q])
      @pagy, @listings = pagy(scope, limit: 50)
    end

    def show
      @bids = @listing.bids.includes(:user).highest_first
    end

    def new
      @listing = Listing.new(ends_at: 7.days.from_now.change(min: 0), min_increment_cents: 100)
    end

    def create
      @listing = Listing.new(listing_params.merge(created_by: Current.user))
      if @listing.save
        redirect_to admin_listing_path(@listing), notice: "Listing saved as a draft."
      else
        render :new, status: :unprocessable_entity
      end
    end

    def edit
      redirect_to admin_listing_path(@listing), alert: "Closed or cancelled listings can't be edited." unless @listing.editable?
    end

    def update
      return redirect_to admin_listing_path(@listing), alert: "Closed or cancelled listings can't be edited." unless @listing.editable?

      if Listings::Update.call(@listing, listing_params_with_photo_changes)
        redirect_to admin_listing_path(@listing), notice: "Listing updated."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      if @listing.draft? && @listing.destroy
        redirect_to admin_listings_path, notice: "Draft deleted."
      else
        redirect_to admin_listing_path(@listing), alert: "Only drafts can be deleted. Cancel the listing instead."
      end
    end

    def publish
      Listings::Publish.call(@listing)
      redirect_to admin_listing_path(@listing), notice: "Listing published. Bidding is open."
    rescue Listings::Publish::Error, ActiveRecord::RecordInvalid => e
      redirect_to admin_listing_path(@listing), alert: e.message
    end

    def cancel
      Listings::Cancel.call(@listing)
      redirect_to admin_listing_path(@listing), notice: "Listing cancelled. Bidders have been notified."
    rescue Listings::Cancel::Error => e
      redirect_to admin_listing_path(@listing), alert: e.message
    end

    private
      def set_listing = @listing = Listing.find(params[:id])

      def listing_params
        params.expect(listing: [ :title, :description, :category_id, :starting_price, :min_increment, :reserve_price,
                                 :ends_at, photos: [] ]).tap do |p|
          p[:photos] = Array(p[:photos]).compact_blank if p.key?(:photos)
          p.delete(:photos) if p[:photos].blank?
        end
      end

      # New uploads are added to the kept photos in one assignment, so validation sees the final set
      # and nothing is attached unless the save succeeds.
      def listing_params_with_photo_changes
        attrs = listing_params
        new_photos = attrs.delete(:photos) || []
        remove_ids = Array(params[:remove_photo_ids]).compact_blank.map(&:to_i)
        if new_photos.any? || remove_ids.any?
          kept = @listing.photos.reject { |photo| remove_ids.include?(photo.id) }.map { |photo| photo.blob.signed_id }
          attrs[:photos] = kept + new_photos
        end
        attrs
      end
  end
end
