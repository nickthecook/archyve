# Retired: dispatch picks up every pending document. Kept for one release so
# jobs queued before the upgrade drain harmlessly; the documents they were for
# are already pending.
class ProcessDocumentJob < ApplicationJob
  queue_as :docling

  def perform(_document)
    Ingestion::DispatchJob.perform_later
  end
end
