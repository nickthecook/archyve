module Ingestion
  # Claims documents for Docling's window: bands first, then round-robin by
  # source. See "Claiming" and "Ordering" in docs/architecture.md.
  class Dispatch
    # Matches index_documents_awaiting_dispatch, so the per-source lookups use it.
    AWAITING = "documents.status = 'pending' OR " \
               "(documents.wanted_version IS NOT NULL AND documents.status IN ('processed', 'failed'))".freeze

    def self.max_in_flight = ENV.fetch("DOCLING_MAX_IN_FLIGHT", 4).to_i

    def self.awaiting = Document.where(AWAITING)

    def call
      Document.transaction do
        slots = self.class.max_in_flight - Document.converting.count
        next [] unless slots.positive?

        ids = Document.where(id: next_ids(slots)).where(AWAITING).lock("FOR UPDATE SKIP LOCKED").pluck(:id)
        claim(ids)
        Document.where(id: ids).to_a
      end
    end

    private

    # The previous verdict stays until Docling accepts the file, so a claim
    # released before then puts the document back exactly as it was.
    def claim(ids)
      Document.where(id: ids).update_all([<<~SQL.squish, { now: Time.current }])
        claimed_from_status = status, status = 'converting', claimed_at = :now,
        docling_task_id = NULL, updated_at = :now
      SQL
    end

    # Postgres refuses FOR UPDATE alongside window functions, so the ranking is
    # its own query and the caller locks what it picked.
    def next_ids(slots)
      Document.connection.select_values(Document.sanitize_sql([<<~SQL, { slots: }]))
        WITH busy AS (
          SELECT source_id, count(*) AS in_flight FROM documents
           WHERE status = 'converting' GROUP BY source_id
        )
        SELECT candidate.id
          FROM sources
          LEFT JOIN endpoints ON endpoints.id = sources.endpoint_id
          LEFT JOIN busy ON busy.source_id = sources.id
         CROSS JOIN LATERAL (
           SELECT documents.id, documents.dispatch_priority,
                  row_number() OVER (PARTITION BY documents.dispatch_priority ORDER BY documents.id) AS rank
             FROM documents
            WHERE documents.source_id = sources.id AND (#{AWAITING})
            ORDER BY documents.dispatch_priority, documents.id
            LIMIT :slots
         ) candidate
         WHERE endpoints.throttled_until IS NULL OR endpoints.throttled_until <= now()
         ORDER BY candidate.dispatch_priority, coalesce(busy.in_flight, 0) + candidate.rank, candidate.id
         LIMIT :slots
      SQL
    end
  end
end
