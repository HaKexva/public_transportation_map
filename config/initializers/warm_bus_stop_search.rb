# frozen_string_literal: true

# The first bus-stop lookup parses the ~10 MB stop index (about 2 s). Load it
# in the background when the web server boots so the first place-search
# keystroke is not the one that pays for it.
Rails.application.config.after_initialize do
  next unless defined?(Rails::Server) && !Rails.env.test?

  Thread.new do
    Transit::BusStopSearch.index
  rescue StandardError => e
    Rails.logger.warn("[warm_bus_stop_search] #{e.class}: #{e.message}")
  end
end
