Rails.application.routes.draw do
  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  get "up" => "rails/health#show", as: :rails_health_check

  root "listings#index"

  # Authentication (Rails generator) plus our own sign-up and password change.
  resource :session
  resources :passwords, param: :token
  get "sign_up" => "registrations#new", as: :sign_up
  post "sign_up" => "registrations#create"
  resource :password_change, only: %i[edit update]

  resources :listings, only: %i[index show] do
    resources :bids, only: :create
  end

  namespace :my do
    get "activity" => "activities#show"
  end

  get "orders/:order_id/payment" => "payments#new", as: :new_order_payment
  post "orders/:order_id/payment" => "payments#create", as: :order_payment

  namespace :admin do
    root "dashboard#show"
    resources :categories, except: :show
    resources :listings do
      member do
        post :publish
        post :cancel
      end
    end
    resources :orders, only: %i[index show] do
      member do
        post :cancel
        post :refund
        post :settle_paid
        post :settle_not_charged
      end
    end
    resources :shipments, only: %i[index show] do
      member do
        post :request_label
        post :retry
        post :retry_with_new_key
        post :advance
        patch :address
        patch :scenario
      end
    end
    resources :users, only: %i[index show] do
      member do
        post :promote
        post :demote
      end
    end
    resources :api_tokens, only: %i[index new create destroy]

    # Mission Control – Jobs. Access is checked by Admin::BaseController (base_controller_class).
    mount MissionControl::Jobs::Engine, at: "/jobs"
  end

  namespace :api, defaults: { format: :json } do
    post "v1/graphql" => "graphql#execute"
    namespace :v1 do
      namespace :admin do
        resources :listings, only: %i[index show] do
          get :bids, on: :member
        end
        resources :categories, only: :index
        resources :users, only: %i[index show]
        resources :bids, only: :index
        resources :orders, only: %i[index show]
        resources :shipments, only: %i[index show]
        get "stats" => "stats#show"
      end
    end
  end

  mount LetterOpenerWeb::Engine, at: "/letter_opener" if Rails.env.development?
end
