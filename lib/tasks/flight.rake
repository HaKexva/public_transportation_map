# frozen_string_literal: true

namespace :flight do
  desc "Learn standard flight tracks from live Flightradar24 + OpenSky (LOOP=1 INTERVAL=180 MINUTES=60 to keep polling)"
  task learn_tracks: :environment do
    interval = Integer(ENV.fetch("INTERVAL", "180"))
    minutes = Integer(ENV.fetch("MINUTES", "60"))
    deadline = Time.current + minutes.minutes
    loop do
      # The feed caches for 20 s; a long-running loop must not reuse a stale snapshot.
      Rails.cache.delete(Transit::Flightradar24Feed::CACHE_KEY)
      summary = Transit::FlightTrackLearner.call
      puts "#{Time.current.in_time_zone('Taipei').strftime('%H:%M:%S')} seen=#{summary.seen} " \
           "complete=#{summary.complete} partial=#{summary.partial} rejected=#{summary.rejected} skipped=#{summary.skipped}"
      summary.errors.uniq.each { |error| puts "  ! #{error}" }

      break unless ENV["LOOP"].present? && Time.current + interval < deadline

      sleep interval
    end
    puts "Run `rails flight:build_geojson` to redraw routes from the learned tracks."
  end

  desc "Redraw public/geojson/flight (and the manifest's flight section) from learned tracks"
  task build_geojson: :environment do
    count = Geojson::RoutesManifestWriter.refresh_flights!
    puts "Wrote #{count} flight routes"
  end

  desc "Show how many real tracks each flight route has"
  task track_status: :environment do
    rows = Transit::FlightScheduleCatalog.routes.keys.map do |slug|
      [ slug, Geojson::FlightTrackLibrary.status(slug) ]
    end
    learned = rows.count { |_, status| status[:complete].positive? }
    rows.each do |slug, status|
      mark = status[:complete].positive? ? "observed" : "great-circle"
      puts format("%-22s %-12s complete=%d partial=%d", slug, mark, status[:complete], status[:partial])
    end
    puts "#{learned}/#{rows.length} routes have an observed track"
  end
end
