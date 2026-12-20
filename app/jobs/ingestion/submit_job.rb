require "digest"

module Ingestion
  # Fetches a claimed document's bytes, if the source has a newer version, and
  # hands them to Docling.
  class SubmitJob < ApplicationJob
    queue_as :docling

    def perform(document)
      return unless document.converting? && document.docling_task_id.nil?

      @claimed_at = document.claimed_at

      @stage = :fetch
      return unchanged(document) if fetch(document) == :unchanged

      feed_collections(document)

      @stage = :extract
      submit(document)
    rescue Http::Throttled
      document.release_claim!
      DispatchJob.perform_later
    rescue Docling::Client::Unreachable
      # No redispatch: it would only claim the next document for the same dead
      # Docling. SweepJob's backstop tries again.
      document.release_claim!
    rescue StandardError => e
      fail!(document, e)
      raise
    end

    private

    # A document with no file yet is fetched whatever version is wanted: one
    # created before scans recorded `wanted_version` has none.
    def fetch(document)
      version = document.wanted_version
      return if document.file.attached? && (version.nil? || version == document.fetched_version)

      bytes = document.source.read(document.external_id)
      checksum = Digest::SHA256.hexdigest(bytes)
      return :unchanged if document.claimed_from_status == "processed" && document.source_metadata["checksum"] == checksum

      attach(document, bytes, version, checksum)
    end

    def submit(document)
      raise Ingestion::MissingFile, "document #{document.id} has no attached file" unless document.file.attached?

      task = document.file.blob.open do |file|
        Docling::Client.new.submit(
          file,
          filename: document.file.filename.to_s,
          content_type: document.file.content_type || "application/octet-stream",
          ocr: document.ocr?
        )
      end
      return unless still_claimed?(document)

      document.submitted!(task.id)
      AwaitJob.perform_later(document, document.await_generation)
    end

    # SweepJob releases a claim that sat too long without a task, and Dispatch
    # may have claimed the document again since. Docling still converts what
    # was submitted here, but nothing collects it.
    def still_claimed?(document)
      document.reload
      document.converting? && document.docling_task_id.nil? && document.claimed_at == @claimed_at
    end

    # The version token moved but the content didn't — a `touch`, a restored
    # backup, a rewritten mtime. Re-converting identical bytes is the expensive
    # mistake this avoids.
    def unchanged(document)
      document.settle_version!(document.wanted_version)
      document.release_claim!
      DispatchJob.perform_later
    end

    # A fetch failure leaves `source_version` alone so the next scan tries
    # again; a file Docling refused, or one too large to take, is settled, so
    # the next scan doesn't.
    def fail!(document, error)
      document.record_failure!(Outcome.classify(error, stage: @stage))
      document.settle_version!(document.fetched_version) if @stage == :extract
      document.settle_version!(document.wanted_version) if error.is_a?(Ingestion::TooLarge)
      document.update!(wanted_version: nil, **Document::UNCLAIMED)
      DispatchJob.perform_later
    end

    def attach(document, bytes, version, checksum)
      document.transaction do
        document.file.attach(
          io: StringIO.new(bytes),
          filename: document.source.filename_for(document),
          content_type: document.content_type || "application/octet-stream"
        )
        document.update!(source_metadata: document.source_metadata.merge(
          "fetched_version" => version, "fetched_checksum" => checksum, "byte_size" => bytes.bytesize
        ))
      end
    end

    # Every time, not only after a fetch: a tombstone back in its source keeps
    # its file but lost its memberships. `feed!` is the system path: it claims
    # or restores the source's own row and never touches a membership a human
    # made.
    def feed_collections(document)
      document.source.fed_collections.each do |collection|
        CollectionMembership.feed!(document: document, collection: collection)
      end
    end
  end
end
