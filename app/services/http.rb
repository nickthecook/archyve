require "faraday"
require "faraday/multipart"
require "faraday/retry"

# One place to build outbound HTTP connections so every service (Docling, Ollama
# via RubyLLM uses its own, sources later) shares the same middleware stack:
# retries with backoff, multipart uploads, and ActiveSupport::Notifications
# instrumentation (which the live pipeline stats will subscribe to).
module Http
  # `methods` has to be spelled out to include PROPFIND: faraday-retry defaults to
  # its own idempotent list, which knows nothing of WebDAV. A listing is a read.
  RETRY_OPTIONS = {
    max: 2,
    interval: 0.5,
    backoff_factor: 2,
    exceptions: [Faraday::TimeoutError, Faraday::ConnectionFailed],
    methods: Faraday::Retry::Middleware::IDEMPOTENT_METHODS + [:propfind]
  }.freeze

  # `raise_errors: false` leaves the response to the caller. Only a crawler
  # wants that: a 301 is a link to follow and a 404 is a fact about the site,
  # and both arrive as exceptions once `raise_error` is in the stack — which
  # throws away the response before anything can read it.
  # `service_name` only labels recorded calls; it falls back to the host, which
  # is uninformative for anything sharing one. See ApiCalls::Kind for which
  # calls through here are recorded at all — most are not.
  # `throttle` is the Endpoint a 429 pauses; see Http::Throttle.
  def self.connection(base_url, timeout: 120, raise_errors: true, service_name: nil, throttle: nil)
    Faraday.new(url: base_url) do |f|
      f.request :multipart
      f.request :url_encoded
      f.request :retry, **RETRY_OPTIONS
      f.request :instrumentation # emits "request.faraday" on ActiveSupport::Notifications
      f.response :raise_error if raise_errors # turn 4xx/5xx into Faraday::Error subclasses
      # Inside :raise_error, so a 429 arrives as a response with its headers
      # rather than as Faraday::TooManyRequestsError.
      f.use Http::Throttle, endpoint: throttle if throttle
      # Last, so it is innermost: inside :raise_error, and reading bodies as
      # they go over the wire.
      f.use ApiCalls::Recorder, service_name: service_name
      f.options.timeout = timeout
      f.adapter Faraday.default_adapter
    end
  end
end
