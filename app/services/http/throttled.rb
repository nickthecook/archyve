module Http
  class Throttled < StandardError
    attr_reader :retry_after

    def initialize(retry_after)
      @retry_after = retry_after
      super("server asked us to wait #{retry_after.ceil}s")
    end
  end
end
