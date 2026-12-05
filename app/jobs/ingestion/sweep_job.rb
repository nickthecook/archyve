module Ingestion
  # Recovers what a dead worker or a restart left behind, then dispatches: the
  # backstop for every slot an event failed to refill.
  class SweepJob < ApplicationJob
    queue_as :docling

    # Long enough for a large fetch and upload to finish.
    UNSUBMITTED_AFTER = 30.minutes

    # AwaitJob touches the document on every poll, so this is many polls missed,
    # and longer than its wait when Docling is unreachable.
    UNAWAITED_AFTER = 2.minutes

    UNINDEXED_AFTER = 2.hours

    def perform
      Document.converting.where(docling_task_id: nil, claimed_at: ...UNSUBMITTED_AFTER.ago).find_each(&:release_claim!)
      Document.converting.where.not(docling_task_id: nil).where(updated_at: ...UNAWAITED_AFTER.ago).find_each do
        resume_awaiting(it)
      end
      Document.indexing.where(updated_at: ...UNINDEXED_AFTER.ago).find_each { IndexJob.perform_later(it) }

      DispatchJob.perform_now
    end

    private

    def resume_awaiting(document)
      generation = document.await_generation + 1
      document.update_columns(await_generation: generation, updated_at: Time.current)
      AwaitJob.perform_later(document, generation)
    end
  end
end
