module Ingestion
  # Polls one Docling task until it finishes, then stores the result and frees
  # the slot. Re-enqueues itself rather than holding a thread for the whole
  # conversion. docling-serve's local engine ignores the poll's `wait`, so the
  # pause between polls is ours.
  class AwaitJob < ApplicationJob
    queue_as :docling

    MAX_ATTEMPTS = 3
    UNREACHABLE_RETRY = 30.seconds

    def self.poll_interval = ENV.fetch("DOCLING_POLL_INTERVAL", 5).to_i.seconds
    def self.conversion_timeout = ENV.fetch("DOCLING_CONVERSION_TIMEOUT", 900).to_i
    def self.queue_timeout = ENV.fetch("DOCLING_QUEUE_TIMEOUT", 3600).to_i

    # `generation` identifies this chain of polls: SweepJob bumps the document's
    # when it starts a replacement, and the chain it replaced stops here.
    # `started_at` is when the task was first seen running, so time spent in
    # Docling's own queue doesn't count towards the timeout.
    def perform(document, generation, started_at = nil)
      task_id = document.docling_task_id
      return unless document.converting? && task_id && document.await_generation == generation

      document.update_columns(updated_at: Time.current)
      task = Docling::Client.new.poll(task_id)
      started_at ||= Time.current if task.started?

      if task.finished?
        collect(document, task_id)
      elsif started_at && started_at < self.class.conversion_timeout.seconds.ago
        stalled(document, task_id, "ran for more than #{self.class.conversion_timeout}s")
      elsif task.queued? && document.claimed_at < self.class.queue_timeout.seconds.ago
        stalled(document, task_id, "waited in Docling's queue for more than #{self.class.queue_timeout}s")
      else
        self.class.set(wait: self.class.poll_interval).perform_later(document, generation, started_at)
      end
    rescue Docling::Client::TaskLost
      lost(document, task_id)
    rescue Docling::Client::Unreachable
      self.class.set(wait: UNREACHABLE_RETRY).perform_later(document, generation, started_at)
    end

    private

    def collect(document, task_id)
      result = Docling::Client.new.result(task_id)
      document.extraction.attach(
        io: StringIO.new(result.raw.to_json), filename: "docling-#{document.id}.json", content_type: "application/json"
      )

      settle(document, task_id) do
        document.settle_version!(document.fetched_version)
        document.update!(
          status: :indexing, conversion_attempts: 0, **Document::UNCLAIMED,
          source_metadata: document.source_metadata.merge("checksum" => document.fetched_checksum)
        )
      end
      IndexJob.perform_later(document)
    rescue Docling::Client::ConversionFailed => e
      fail!(document, task_id, e)
    end

    # Docling restarted, or was killed — possibly by this very file.
    def lost(document, task_id)
      settle(document, task_id) do
        attempts = document.conversion_attempts + 1
        next stalled!(document, "Docling lost the task #{attempts} times") if attempts >= MAX_ATTEMPTS

        document.update!(conversion_attempts: attempts)
        document.release_claim!
      end
    end

    def stalled(document, task_id, reason)
      settle(document, task_id) { stalled!(document, reason) }
    end

    def stalled!(document, reason)
      record_failure!(document, Ingestion::ConversionStalled.new(reason))
    end

    def fail!(document, task_id, error)
      settle(document, task_id) { record_failure!(document, error) }
    end

    # Settled versions aren't retried by the next scan: the file is the problem.
    def record_failure!(document, error)
      document.record_failure!(Outcome.classify(error, stage: :extract))
      document.settle_version!(document.fetched_version)
      document.update!(conversion_attempts: 0, **Document::UNCLAIMED)
    end

    # Under the row lock, and only while the document still holds this task.
    def settle(document, task_id)
      document.with_lock do
        yield if document.converting? && document.docling_task_id == task_id
      end
      DispatchJob.perform_later
    end
  end
end
