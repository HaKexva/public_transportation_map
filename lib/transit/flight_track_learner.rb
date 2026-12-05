# frozen_string_literal: true

module Transit
  # One learning pass: take the domestic aircraft Flightradar24 sees right now,
  # fetch each one's real flown track from OpenSky, and file it in
  # Geojson::FlightTrackLibrary under the catalog route it is flying.
  #
  # Run it every few minutes (rake flight:learn_tracks LOOP=1). Flights are
  # recorded as partial while airborne and become complete once they land, so
  # a route gains a standard track after its first fully observed flight.
  class FlightTrackLearner
    Summary = Struct.new(:seen, :complete, :partial, :rejected, :skipped, :errors, keyword_init: true)

    # Within this distance of the destination the aircraft is on its way down;
    # that is when a flight is re-fetched so the landing is captured. Earlier in
    # the flight one fetch per aircraft is enough (OpenSky credits are scarce).
    APPROACH_RADIUS_M = 80_000.0

    def self.call(**options)
      new(**options).call
    end

    def initialize(feed: Flightradar24Feed, tracks: OpenskyTrackFeed, library: Geojson::FlightTrackLibrary, root: nil, observed_on: nil)
      @feed = feed
      @tracks = tracks
      @library = library
      @root = root
      @observed_on = observed_on
    end

    def call
      summary = Summary.new(seen: 0, complete: 0, partial: 0, rejected: 0, skipped: 0, errors: [])
      result = @feed.call
      Array(result.aircraft).each do |row|
        match = FlightLivePositionQuery.match_route(row)
        next summary.skipped += 1 unless match && row[:icao24].present?

        summary.seen += 1
        next summary.skipped += 1 unless worth_fetching?(row, match)

        track = @tracks.call(row[:icao24])
        unless track.present?
          summary.skipped += 1
          summary.errors << "#{row[:flight]}: #{track.error}" if track.error
          next
        end

        outcome = @library.record!(**record_args(row, match, track))
        summary[outcome] += 1
      end
      summary
    end

    private

    def worth_fetching?(row, match)
      destination = @library.endpoints(match[:route], match[:direction]).last
      return true if @library.distance_m([ row[:lng], row[:lat] ], destination) <= APPROACH_RADIUS_M

      pending_args = { slug: match[:slug], direction: match[:direction], icao24: row[:icao24] }
      pending_args[:root] = @root if @root
      pending_args[:observed_on] = @observed_on if @observed_on
      !@library.pending?(**pending_args)
    end

    def record_args(row, match, track)
      args = {
        slug: match[:slug],
        direction: match[:direction],
        key: "#{row[:icao24]}-#{track.points.first.last}",
        flight: row[:flight],
        points: track.points.map { |lat, lng, *| [ lng, lat ] }
      }
      args[:observed_on] = @observed_on if @observed_on
      args[:root] = @root if @root
      args
    end
  end
end
