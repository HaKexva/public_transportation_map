ENV["RAILS_ENV"] ||= "test"
# Local .env may pause TDX for quota; tests still need the client online.
ENV["TDX_ENABLED"] = "true"
require_relative "../config/environment"
require "rails/test_help"

# YouBike's feed is a live ~6 MB download and itinerary planning reads it on
# every search. Keep tests offline: the default download fails fast, so the
# feed reports no stations. Feed tests pass their own fetcher and bypass this.
Transit::YoubikeFeed.prepend(Module.new do
  private

  def download
    raise Transit::YoubikeFeed::Error, "YouBike download disabled in tests"
  end
end)

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # A refused Google key switches the geocoder off for a while; never let
    # that leak from one test into the next.
    setup { Transit::Itinerary::Geocoder.reset_denied! }

    # Add more helper methods to be used by all tests here...
  end
end
