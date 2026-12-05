# frozen_string_literal: true

require "test_helper"

class GeojsonFlightTrackLibraryTest < ActiveSupport::TestCase
  Library = Geojson::FlightTrackLibrary

  setup do
    @root = Rails.root.join("tmp/flight_tracks_#{SecureRandom.hex(4)}")
  end

  teardown do
    FileUtils.rm_rf(@root)
  end

  # TSA → MZG, roughly the great circle, with some lateral wobble.
  def tsa_mzg(offset = 0.0)
    [
      [ 121.5516, 25.0696 ], [ 121.2, 24.9 + offset ], [ 120.8, 24.6 + offset ], [ 120.4, 24.3 + offset ],
      [ 120.0, 23.95 + offset ], [ 119.8, 23.75 ], [ 119.6283, 23.5687 ]
    ]
  end

  def record(points, key: "a-1", direction: "forward", **options)
    Library.record!(slug: "mandarin_tsa_mzg", direction:, key:, flight: "AE377", points:, root: @root, **options)
  end

  test "a flight that reaches the destination is complete and becomes the track" do
    assert_equal :complete, record(tsa_mzg)

    track = Library.track_for("mandarin_tsa_mzg", root: @root)
    assert_in_delta 121.5525, track.first[0], 0.0001
    assert_in_delta 25.0697, track.first[1], 0.0001
    assert_in_delta 119.6283, track.last[0], 0.0001
    assert_in_delta 23.5687, track.last[1], 0.0001
    assert_operator track.length, :>=, 3
  end

  test "a flight that stops 20 km short of the destination is only partial" do
    short = tsa_mzg.first(6) + [ [ 119.7, 23.39 ] ]

    assert_equal :partial, record(short, key: "short-20")
    assert_nil Library.track_for("mandarin_tsa_mzg", root: @root)
  end

  test "fixes past the closest approach to the destination are trimmed off the track" do
    # Closest fix ~10 km out, then the aircraft drifts to ~13 km out before
    # OpenSky loses it; the tail beyond the closest point must not be drawn.
    flown = tsa_mzg.first(6) + [ [ 119.72, 23.6 ], [ 119.55, 23.47 ] ]

    assert_equal :complete, record(flown, key: "overshoot-1")

    track = Library.track_for("mandarin_tsa_mzg", root: @root)
    refute track.any? { |point| point[0] < 119.6 }, "expected the overshoot fix to be trimmed"
    assert_equal track.last, [ 119.6283, 23.5687 ]
  end

  test "an unfinished flight is kept as partial and never drawn" do
    assert_equal :partial, record(tsa_mzg.first(4))

    assert_nil Library.track_for("mandarin_tsa_mzg", root: @root)
    assert_equal({ complete: 0, partial: 1 }, Library.status("mandarin_tsa_mzg", root: @root))
  end

  test "a later pass for the same flight upgrades the partial to complete" do
    assert_equal :partial, record(tsa_mzg.first(4))
    assert_equal :complete, record(tsa_mzg)

    assert_equal({ complete: 1, partial: 0 }, Library.status("mandarin_tsa_mzg", root: @root))
  end

  test "a finished flight is not downgraded by a shorter later fetch" do
    record(tsa_mzg)
    assert_equal :complete, record(tsa_mzg.first(4))

    assert_equal({ complete: 1, partial: 0 }, Library.status("mandarin_tsa_mzg", root: @root))
  end

  test "rejects tracks that do not start at the origin airport or have reception holes" do
    mid_flight = tsa_mzg.drop(3)
    assert_equal :rejected, record(mid_flight, key: "b-1")

    holey = [ [ 121.5516, 25.0696 ], [ 119.6283, 23.5687 ] ]
    holey.insert(1, [ 120.0, 24.0 ])
    assert_equal :rejected, record(holey, key: "c-1")
  end

  test "rejects a holding-pattern orbit so it cannot become the drawn route" do
    # Cruise toward Magong, then two orbits in a ~10 km patch, then continue.
    hold_center = [ 120.47, 23.96 ]
    orbit = (0...16).map do |i|
      angle = i * Math::PI / 4
      [ hold_center[0] + 0.04 * Math.cos(angle), hold_center[1] + 0.04 * Math.sin(angle) ]
    end
    flown = [
      [ 121.5516, 25.0696 ], [ 121.2, 24.9 ], [ 120.8, 24.6 ], [ 120.5, 24.1 ]
    ] + orbit + [
      [ 120.2, 23.85 ], [ 119.9, 23.7 ], [ 119.6283, 23.5687 ]
    ]

    assert_equal :rejected, record(flown, key: "hold-1")
    assert_nil Library.track_for("mandarin_tsa_mzg", root: @root)
  end

  test "track_for skips a stored holding-pattern sample" do
    path = @root.join("mandarin_tsa_mzg.json")
    FileUtils.mkdir_p(@root)
    hold_center = [ 120.47, 23.96 ]
    orbit = (0...16).map do |i|
      angle = i * Math::PI / 4
      [ (hold_center[0] + 0.04 * Math.cos(angle)).round(4), (hold_center[1] + 0.04 * Math.sin(angle)).round(4) ]
    end
    points = [
      [ 121.5516, 25.0696 ], [ 121.2, 24.9 ], [ 120.8, 24.6 ], [ 120.5, 24.1 ]
    ] + orbit + [
      [ 120.2, 23.85 ], [ 119.9, 23.7 ], [ 119.6283, 23.5687 ]
    ]
    path.write(JSON.pretty_generate({
      "slug" => "mandarin_tsa_mzg",
      "samples" => [ {
        "key" => "hold-stored",
        "flight" => "AE1",
        "direction" => "forward",
        "complete" => true,
        "observed_on" => Date.current.to_s,
        "points" => points
      } ]
    }))

    assert_nil Library.track_for("mandarin_tsa_mzg", root: @root)
  end

  test "reverse flights are flipped into the route's forward orientation" do
    flown = tsa_mzg.reverse
    assert_equal :complete, record(flown, direction: "reverse", key: "r-1")

    track = Library.track_for("mandarin_tsa_mzg", root: @root)
    assert_in_delta 121.5525, track.first[0], 0.0001
    assert_in_delta 119.6283, track.last[0], 0.0001
    assert_equal track.map(&:first), track.map(&:first).sort.reverse, "expected longitude to fall from TSA toward MZG"
  end

  test "the standard track is the medoid, so one odd flight does not win" do
    record(tsa_mzg(0.0), key: "n-1")
    record(tsa_mzg(0.02), key: "n-2")
    record(tsa_mzg(-0.02), key: "n-3")
    # Weather detour well north of the usual corridor.
    record(tsa_mzg(0.4), key: "n-4")
    record(tsa_mzg(0.0), key: "n-5")

    track = Library.track_for("mandarin_tsa_mzg", root: @root)
    detour_point = tsa_mzg(0.4)[3]
    assert track.none? { |lon, lat| (lon - detour_point[0]).abs < 0.05 && (lat - detour_point[1]).abs < 0.05 },
           "the weather-detour flight must not become the standard track"
  end

  test "tracks are simplified without losing a real bend" do
    straight = (0..40).map { |i| [ 121.5516 + (119.6283 - 121.5516) * i / 40.0, 25.0696 + (23.5687 - 25.0696) * i / 40.0 ] }
    straight[20][1] += 0.4 # a 40 km bend in the middle
    assert_equal :complete, record(straight, key: "s-1")

    stored = Library.read("mandarin_tsa_mzg", root: @root)["samples"].first["points"]
    assert_operator stored.length, :<, straight.length
    assert stored.any? { |lon, lat| (lon - straight[20][0]).abs < 0.01 && (lat - straight[20][1]).abs < 0.01 }
  end

  test "pending? is true only for today's unfinished flight of that aircraft" do
    record(tsa_mzg.first(4), key: "89914a-1796295101", observed_on: Date.new(2026, 12, 3))
    args = { slug: "mandarin_tsa_mzg", direction: "forward", icao24: "89914a", observed_on: Date.new(2026, 12, 3), root: @root }

    assert Library.pending?(**args)
    assert_not Library.pending?(**args, observed_on: Date.new(2026, 12, 4))
    assert_not Library.pending?(**args, icao24: "89913a")
    assert_not Library.pending?(**args, direction: "reverse")
  end

  test "stale partial samples are pruned" do
    old = Date.current - 5
    record(tsa_mzg.first(4), key: "old-1", observed_on: old)
    record(tsa_mzg, key: "fresh-1")

    keys = Library.read("mandarin_tsa_mzg", root: @root)["samples"].map { |sample| sample["key"] }
    assert_equal [ "fresh-1" ], keys
  end

  test "completeness comes from the points, not the stored flag" do
    record(tsa_mzg)
    path = @root.join("mandarin_tsa_mzg.json")
    payload = JSON.parse(path.read)
    payload["samples"].each { |sample| sample["complete"] = false }
    path.write(JSON.generate(payload))

    assert_equal({ complete: 1, partial: 0 }, Library.status("mandarin_tsa_mzg", root: @root))
    assert Library.track_for("mandarin_tsa_mzg", root: @root)
  end

  test "a track that stops ~10 km short still counts: the final approach is straight" do
    # Last fix ~10 km from Magong, where OpenSky stops hearing the aircraft.
    short = tsa_mzg.first(6) + [ [ 119.72, 23.6 ] ]
    assert_equal :complete, record(short, key: "short-1")
  end

  test "unknown routes and directions are rejected" do
    assert_equal :rejected, Library.record!(slug: "nope", direction: "forward", key: "x", flight: "X", points: tsa_mzg, root: @root)
    assert_equal :rejected, record(tsa_mzg, direction: "sideways")
  end
end
