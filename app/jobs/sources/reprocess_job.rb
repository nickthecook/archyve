module Sources
  # Feeds a source's documents back through extraction, a window at a time.
  #
  # The job does not convert anything itself; it marks documents `pending` in
  # the background band and re-schedules itself to top the window up as
  # dispatch drains them. Most of a run has not been marked yet when someone
  # presses stop, which is what makes stopping mean something.
  class ReprocessJob < ApplicationJob
    queue_as :ingestion

    # One walker per run. Without this the re-schedule below can overlap with a
    # sweep or a retry and enqueue the same window twice.
    limits_concurrency key: ->(run) { run.source_id }, to: 1, duration: 30.minutes

    # How much of this source to allow in the pipeline at once, and how often to
    # look. The window is a throttle second and a cancellation budget first: it
    # is the most work a stop button cannot call back.
    WINDOW = 25
    POLL = 10.seconds

    def perform(run)
      return unless run.running?

      batch = next_batch(run)
      return run.complete! if batch.nil?

      hand_over(run, batch) if batch.any?
      self.class.set(wait: POLL).perform_later(run)
    end

    private

    # nil means the run is out of documents — distinct from an empty batch,
    # which means the window is full and there is more to come.
    def next_batch(run)
      room = WINDOW - run.in_flight
      return [] if room <= 0

      batch = run.candidates.limit(room).to_a
      batch.presence
    end

    # Not `enqueue`: that is ActiveJob's own, and perform_later calls it.
    #
    # update_all, not a save apiece: each document's status callback rebuilds
    # and broadcasts its whole show page, which at this size is the expensive
    # part of the operation and nobody is watching most of it. The pages that
    # are open poll, and the pipeline broadcasts properly once it moves them.
    #
    # A document a scan already wants keeps its band if that is ahead of this one.
    def hand_over(run, batch)
      Document.where(id: batch.map(&:id)).update_all([<<~SQL.squish, { band: Document::DISPATCH_PRIORITIES[:background], now: Time.current }])
        status = 'pending', outcome_stage = NULL, outcome_kind = NULL, outcome_detail = NULL, updated_at = :now,
        dispatch_priority = CASE WHEN wanted_version IS NULL THEN :band ELSE LEAST(dispatch_priority, :band) END
      SQL
      run.record_enqueued!(batch)
      Ingestion::DispatchJob.perform_later
    end
  end
end
