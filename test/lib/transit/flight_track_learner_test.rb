# frozen_string_literal: true

require "test_helper"

class Transit::FlightTrackLearnerTest < ActiveSupport::TestCase
  Feed = Struct.new(:aircraft) do
    def call = Transit::Flightradar24Feed::Result.new(aircraft: aircraft, stale: false)
  end

  class FakeTracks
    attr_reader :calls

    def initialize(result)
      @result = result
      @calls = []
    end

    def call(icao24)
      @calls << icao24
      @result
    end
  end

  TSA_MZG = [
    [ 25.0696, 121.5516 ], [ 24.9, 121.2 ], [ 24.6, 120.8 ], [ 24.3, 120.4 ],
    [ 23.95, 120.0 ], [ 23.75, 119.8 ], [ 23.5687, 119.6283 ]
  ].freeze

  setup do
    @root = Rails.root.join("tmp/flight_tracks_#{SecureRandom.hex(4)}")
    @today = Date.new(2026, 12, 3)
  end

  teardown do
    FileUtils.rm_rf(@root)
  end

  def aircraft(lat: 24.0, lng: 120.0, flight: "AE-377", origin: "TSA", destination: "MZG", icao24: "89914a")
    { id: "42d44e93", icao24: icao24, flight: flight, callsign: "MDA377", origin: origin, destination: destination,
      lat: lat, lng: lng, on_ground: false }
  end

  def track(points, started_at: 1_796_295_101)
    rows = points.each_with_index.map { |(lat, lng), i| [ lat, lng, 3000.0, false, started_at + i * 60 ] }
    Transit::OpenskyTrackFeed::Result.new(points: rows, started_at: started_at)
  end

  def learn(aircraft_rows, tracks)
    Transit::FlightTrackLearner.call(feed: Feed.new(aircraft_rows), tracks: tracks, root: @root, observed_on: @today)
  end

  test "records a finished flight under its catalog route" do
    tracks = FakeTracks.new(track(TSA_MZG))
    summary = learn([ aircraft(lat: 23.6, lng: 119.7) ], tracks)

    assert_equal 1, summary.complete
    assert_equal [ "89914a" ], tracks.calls
    assert_equal({ complete: 1, partial: 0 }, Geojson::FlightTrackLibrary.status("mandarin_tsa_mzg", root: @root))
  end

  test "an airborne flight is recorded as partial" do
    summary = learn([ aircraft ], FakeTracks.new(track(TSA_MZG.first(4))))

    assert_equal 1, summary.partial
  end

  test "does not refetch an unfinished flight until it nears the destination" do
    learn([ aircraft ], FakeTracks.new(track(TSA_MZG.first(4))))

    far = FakeTracks.new(track(TSA_MZG.first(5)))
    summary = learn([ aircraft(lat: 24.3, lng: 120.4) ], far)
    assert_equal [], far.calls
    assert_equal 1, summary.skipped

    near = FakeTracks.new(track(TSA_MZG))
    summary = learn([ aircraft(lat: 23.62, lng: 119.7) ], near)
    assert_equal [ "89914a" ], near.calls
    assert_equal 1, summary.complete
  end

  test "ignores aircraft that are not on a catalog route or lack an icao24" do
    tracks = FakeTracks.new(track(TSA_MZG))
    summary = learn(
      [ aircraft(origin: "TPE", destination: "NRT", flight: "CI-100"), aircraft(icao24: nil) ],
      tracks
    )

    assert_equal [], tracks.calls
    assert_equal 0, summary.seen
  end

  test "reports why a track could not be fetched" do
    failed = Transit::OpenskyTrackFeed::Result.new(points: [], started_at: nil, error: "OpenSky rate limited")
    summary = learn([ aircraft ], FakeTracks.new(failed))

    assert_equal 1, summary.skipped
    assert_includes summary.errors.first, "rate limited"
  end
end
