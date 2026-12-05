Rails.application.routes.draw do
  # Chrome DevTools requests this when open; not part of the app.
  get "/.well-known/appspecific/com.chrome.devtools.json", to: proc { [ 204, {}, [] ] }

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check
  get "up/schedules" => "schedules_health#show", as: :schedules_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Flat bus GeoJSON paths used by pre-reorganize manifests → nested city folders.
  get "/geojson/bus/:slug", to: "bus_geojson_redirects#show",
      constraints: { slug: /[^\/]+\.geojson/ },
      format: false

  root "dashboards#show", defaults: { page_mode: "lookup", transport_mode: "rail" }
  get "bus", to: "dashboards#show", defaults: { page_mode: "lookup", transport_mode: "bus" }, as: :bus_map
  get "ferry", to: "dashboards#show", defaults: { page_mode: "lookup", transport_mode: "ferry" }, as: :ferry_map
  get "flight", to: "dashboards#show", defaults: { page_mode: "lookup", transport_mode: "flight" }, as: :flight_map
  get "bike", to: "dashboards#show", defaults: { page_mode: "lookup", transport_mode: "bike" }, as: :bike_map
  get "plan", to: "dashboards#show", defaults: { page_mode: "plan", transport_mode: "rail" }, as: :plan_map
  get "rail", to: redirect("/")
  get "fare", to: "fares#index", as: :fare
  get "fare/plan", to: "fares#plan", as: :fare_plan
  get "fare/:mode", to: "fares#mode", as: :fare_mode, constraints: { mode: /metro|tra|hsr|bus|ferry|flight/ }

  resources :routes, only: [ :show ], param: :id
  resources :problem_reports, only: [ :index, :update ] do
    get :export, on: :collection
  end

  namespace :api do
    resources :vehicles, only: [ :index ]
    resources :schedules, only: [ :index ]
    resources :station_boards, only: [ :index ]
    resources :station_infos, only: [ :index ]
    resources :bus_arrivals, only: [ :index ]
    resources :bus_route_details, only: [ :index ]
    resources :bus_route_arrivals, only: [ :index ]
    resources :bus_through_routes, only: [ :index ]
    resources :bus_stops, only: [ :index ]
    resources :itineraries, only: [ :create ] do
      get :places, on: :collection
    end
    resources :fares, only: [ :create ]
    get "fare_lookup/choices", to: "fare_lookup#choices", as: :fare_lookup_choices
    get "fare_lookup/quote", to: "fare_lookup#quote", as: :fare_lookup_quote
    resources :alerts, only: [ :index ]
    get "traffic/shapes", to: "traffic#shapes", as: :traffic_shapes
    get "traffic/live", to: "traffic#live", as: :traffic_live
    get "traffic/roads", to: "traffic#roads", as: :traffic_roads
    resources :youbike_stations, only: [ :index ]
    resources :water_air_route_details, only: [ :index ]
    resources :problem_reports, only: [ :create ]
  end
end
