module Api
  class GraphqlController < V1::Admin::BaseController
    def execute
      result = AdminApiSchema.execute(
        params[:query],
        variables: params[:variables].presence || {},
        operation_name: params[:operationName],
        context: { api_token: @api_token }
      )
      render json: result
    rescue GraphQL::ExecutionError => error
      render json: { errors: [ { message: error.message } ] }, status: :unprocessable_entity
    end
  end
end
