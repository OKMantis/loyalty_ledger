Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  post "accounts/:id/earn", to: "accounts#earn"
  post "accounts/:id/redeem", to: "accounts#redeem"
  post "entries/:id/reverse", to: "entries#reverse"
  get "accounts/:id/balance", to: "accounts#balance"
end
