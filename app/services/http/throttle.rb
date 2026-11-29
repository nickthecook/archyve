module Http
  # Turns a server's "slow down" into Http::Throttled, and holds back every
  # connection to the same endpoint until the wait it asked for is over.
  class Throttle < Faraday::Middleware
    DEFAULT_WAIT = 60
    MAX_WAIT = 1.hour.to_i

    def initialize(app, endpoint:)
      super(app)
      @endpoint = endpoint
    end

    def on_request(_env)
      remaining = endpoint.throttle_remaining
      raise Throttled, remaining if remaining
    end

    def on_complete(env)
      return unless throttled?(env)

      wait = wait_for(env.response_headers)
      endpoint.throttle_for!(wait)
      raise Throttled, wait
    end

    private

    attr_reader :endpoint

    # Graph answers 503 with Retry-After when it is the service, not our app,
    # that is over its limit.
    def throttled?(env)
      env.status == 429 || (env.status == 503 && env.response_headers["Retry-After"].present?)
    end

    def wait_for(headers)
      (retry_after(headers["Retry-After"]) || DEFAULT_WAIT).ceil.clamp(1, MAX_WAIT)
    end

    # Either delay-seconds or an HTTP-date.
    def retry_after(value)
      return if value.blank?
      return value.to_i if value.match?(/\A\d+\z/)

      Time.httpdate(value) - Time.current
    rescue ArgumentError
      nil
    end
  end
end
