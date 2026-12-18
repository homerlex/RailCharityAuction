module Admin
  class DashboardController < BaseController
    def show
      @stats = Reports::Stats.new
    end
  end
end
