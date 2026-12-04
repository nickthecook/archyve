module Docling
  # Thin client over docling-serve. `convert` is the synchronous call; `submit`,
  # `poll` and `result` are the asynchronous task API that replaces it — see
  # "Asynchronous extraction" in docs/architecture.md.
  class Client
    class Error < StandardError; end

    # Nothing answered, or something in front of docling answered for it: it's
    # down, misaddressed, or too slow. Whoever reads this goes and looks at the
    # deployment — the document is fine and will process on a retry.
    class Unreachable < Error; end

    # Docling answered, and said no. This one *is* about the document: the file
    # is corrupt, empty, encrypted, or a format it won't open. Retrying changes
    # nothing; replacing the file might.
    class ConversionFailed < Error; end

    # Docling has no record of the task. Its tasks live in process memory, so
    # this means it restarted or was killed since the task was submitted.
    class TaskLost < Error; end

    CONVERT_PATH = "/v1/convert/file".freeze
    ASYNC_CONVERT_PATH = "/v1/convert/file/async".freeze
    STATUS_PATH = "/v1/status/poll/%s".freeze
    RESULT_PATH = "/v1/result/%s".freeze

    # We only need the structured DoclingDocument that the chunker walks. Asking
    # for a second format (e.g. md for display) means a repeated `to_formats`
    # form field, which Faraday's multipart array encoding gets wrong — defer
    # that to the UI task (likely via the async JSON-body endpoint).
    TO_FORMAT = "json".freeze

    # Extra read time on top of a long-poll's `wait`, so the connection doesn't
    # give up just as docling answers.
    POLL_GRACE = 10

    def initialize(base_url: ENV.fetch("DOCLING_URL", "http://localhost:5001"), timeout: 300)
      @conn = Http.connection(base_url, timeout: timeout)
    end

    # `io` is anything Faraday::Multipart::FilePart accepts (File, StringIO, path).
    def convert(io, filename:, content_type: "application/octet-stream", ocr: true)
      translating_errors do
        response = @conn.post(CONVERT_PATH, form(io, filename, content_type, ocr))
        parse_result(response)
      end
    end

    def submit(io, filename:, content_type: "application/octet-stream", ocr: true)
      translating_errors do
        Task.from(JSON.parse(@conn.post(ASYNC_CONVERT_PATH, form(io, filename, content_type, ocr)).body))
      end
    end

    # Holds the request open for up to `wait` seconds, answering as soon as the
    # task changes state.
    def poll(task_id, wait:)
      translating_errors(task_id:) do
        response = @conn.get(format(STATUS_PATH, task_id), { wait: }) do |request|
          request.options.timeout = wait + POLL_GRACE
        end
        Task.from(JSON.parse(response.body))
      end
    end

    def result(task_id)
      translating_errors(task_id:) { parse_result(@conn.get(format(RESULT_PATH, task_id))) }
    end

    private

    # `do_ocr` is sent on every request rather than only when false. Docling's
    # default is true, so omitting it would leave the expensive choice as the
    # implicit one, and a request that doesn't say what it wants is a request
    # whose behaviour changes when docling's defaults do.
    #
    # Images come back as placeholders: the chunker reads only text, and
    # embedded images can make the JSON many times the size of the text.
    def form(io, filename, content_type, ocr)
      {
        "files" => Faraday::Multipart::FilePart.new(io, content_type, filename),
        "to_formats" => TO_FORMAT,
        "do_ocr" => ocr.to_s,
        "image_export_mode" => "placeholder"
      }
    end

    def parse_result(response)
      Result.new(JSON.parse(response.body)).tap { ensure_success!(it) }
    end

    def translating_errors(task_id: nil)
      yield
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Unreachable, "docling did not respond: #{e.class}: #{e.message}"
    rescue Faraday::ResourceNotFound => e
      raise error_for(e) unless task_id

      raise TaskLost, "docling has no task #{task_id}"
    rescue Faraday::Error => e
      raise error_for(e)
    end

    # A Faraday error carrying a response means docling answered, and the status
    # says whose problem it is: 5xx is docling (or a proxy) breaking, which
    # re-uploading will never fix; 4xx is docling refusing this particular file.
    #
    # The body comes along deliberately. It is the one place docling says *why*,
    # and flattening every failure here into one untyped sentence is what left
    # production unable to tell a dead service from a bad PDF.
    def error_for(error)
      status = error.response&.dig(:status)
      message = "docling returned #{status || 'an error'}: #{body_snippet(error)}"

      status.nil? || status >= 500 ? Unreachable.new(message) : ConversionFailed.new(message)
    end

    def body_snippet(error)
      body = error.response&.dig(:body)
      body.is_a?(String) ? body.strip.truncate(300) : error.message
    end

    # Docling's own verdict on a 200: it reports a per-file outcome in the
    # envelope rather than with a status code, so a 200 is not yet an answer.
    #
    # A partial conversion is *returned*, not raised — it is a document with a
    # shortfall, and what to do about that is the pipeline's call, not the
    # transport's. See Docling::Result#partial? and Ingestion::Outcome.
    def ensure_success!(result)
      return if result.success? || result.partial?

      raise ConversionFailed,
        "docling conversion failed (status=#{result.status.inspect}): #{result.errors.inspect}".truncate(300)
    end
  end
end
