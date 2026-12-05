# frozen_string_literal: true

require "net/http"
require "uri"

module Transit
  # GET requests over a per-thread, kept-open connection. A fresh HTTPS
  # connection costs 0.3–0.8 s of TCP + TLS before the first byte; as-you-type
  # search and street-path lookups hit the same few hosts over and over, so
  # reusing the socket removes that from every request after the first.
  module KeepAliveHttp
    IDLE_LIMIT = 20 # seconds; servers close idle sockets soon after this

    module_function

    # Returns the Net::HTTPResponse. Raises on network errors like Net::HTTP.
    def get(uri, headers: {}, open_timeout: 3, read_timeout: 5)
      attempts = 0
      begin
        attempts += 1
        http = connection(uri, open_timeout:, read_timeout:)
        request = Net::HTTP::Get.new(uri)
        headers.each { |key, value| request[key] = value }
        response = http.request(request)
        touch(uri)
        response
      rescue EOFError, IOError, SystemCallError, OpenSSL::SSL::SSLError
        discard(uri)
        retry if attempts < 2
        raise
      rescue StandardError
        discard(uri)
        raise
      end
    end

    def connection(uri, open_timeout:, read_timeout:)
      key = key_for(uri)
      pool = (Thread.current[:transit_keep_alive_http] ||= {})
      entry = pool[key]
      if entry && (!entry[:http].started? || Process.clock_gettime(Process::CLOCK_MONOTONIC) - entry[:used] > IDLE_LIMIT)
        finish(entry[:http])
        entry = nil
      end
      unless entry
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = open_timeout
        http.read_timeout = read_timeout
        http.start
        entry = pool[key] = { http:, used: now }
      end
      entry[:http].open_timeout = open_timeout
      entry[:http].read_timeout = read_timeout
      entry[:http]
    end

    def touch(uri)
      entry = Thread.current[:transit_keep_alive_http]&.dig(key_for(uri))
      entry[:used] = now if entry
    end

    def discard(uri)
      entry = Thread.current[:transit_keep_alive_http]&.delete(key_for(uri))
      finish(entry[:http]) if entry
    end

    def finish(http)
      http.finish if http.started?
    rescue StandardError
      nil
    end

    def key_for(uri)
      [ uri.scheme, uri.host, uri.port ]
    end

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
