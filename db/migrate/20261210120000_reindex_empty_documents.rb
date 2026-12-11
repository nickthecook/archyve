# Documents that failed only for being empty are now processed with a caveat.
# Their failure was a file verdict, so no scan would retry them; backdating
# puts them past Ingestion::SweepJob's UNINDEXED_AFTER, so its next run
# re-indexes them from the stored extraction.
class ReindexEmptyDocuments < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL.squish
      UPDATE documents
      SET status = 'indexing', outcome_stage = NULL, outcome_kind = NULL, outcome_detail = NULL,
          updated_at = NOW() - INTERVAL '1 day'
      WHERE status = 'failed'
        AND outcome_kind = 'conversion_rejected'
        AND outcome_detail LIKE 'Ingestion::NothingReadable: extraction produced no text%'
        AND EXISTS (
          SELECT 1 FROM active_storage_attachments
          WHERE record_type = 'Document' AND record_id = documents.id AND name = 'extraction'
        )
    SQL
  end

  def down; end
end
