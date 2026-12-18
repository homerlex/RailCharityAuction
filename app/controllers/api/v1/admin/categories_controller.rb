module Api
  module V1
    module Admin
      class CategoriesController < BaseController
        def index
          @categories = paginate(Category.ordered)
        end
      end
    end
  end
end
