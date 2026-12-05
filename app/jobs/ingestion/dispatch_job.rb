module Ingestion
  # Fills Docling's free slots. Enqueued whenever a slot frees, and on a
  # schedule by SweepJob for whatever that misses.
  class DispatchJob < ApplicationJob
    queue_as :docling

    def perform
      ActiveJob.perform_all_later(Dispatch.new.call.map { SubmitJob.new(it) })
    end
  end
end
