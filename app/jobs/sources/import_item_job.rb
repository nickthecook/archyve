module Sources
  # Retired: a scan now records `wanted_version` and dispatch fetches. Kept for
  # one release so imports queued before the upgrade still land.
  class ImportItemJob < ApplicationJob
    queue_as :ingestion

    def perform(document, version)
      document.update!(wanted_version: version)
      Ingestion::DispatchJob.perform_later
    end
  end
end
