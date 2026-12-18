module Api
  module V1
    module Admin
      class StatsController < BaseController
        def show
          @stats = Reports::Stats.new
        end
      end
    end
  end
end
