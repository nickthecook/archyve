module Ingestion
  # Chunks, embeds and stores a document from the Docling result AwaitJob kept.
  # Docling is done with it by now, so this runs on the ingestion pool.
  class IndexJob < ApplicationJob
    queue_as :ingestion

    limits_concurrency key: ->(document) { document.id }, to: 1, duration: 2.hours

    # Tags whatever a stage threw with the name of that stage, so the rescue
    # below can say *where* indexing gave up.
    class StageError < StandardError
      attr_reader :stage, :original

      def initialize(stage, original)
        @stage = stage
        @original = original
        super("#{stage}: #{original.class}: #{original.message}")
      end
    end

    def perform(document)
      return unless document.indexing?

      result = stage(:extract) { Docling::Result.new(JSON.parse(document.extraction.download)) }
      chunks = stage(:chunk) { chunk(result) }
      stage(:store) { store(document, chunks) }

      finish(document, result, chunks)
    rescue StageError => e
      record_failure(document, Outcome.classify(e.original, stage: e.stage))
      raise e.original
    rescue StandardError => e
      record_failure(document, Outcome.classify(e))
      raise
    end

    private

    # Nested stages keep the innermost name: embedding happens inside `store`,
    # and "embed" is the answer worth having there.
    def stage(name)
      yield
    rescue StageError
      raise
    rescue StandardError => e
      raise StageError.new(name, e)
    end

    def finish(document, result, chunks)
      if chunks.empty?
        document.record_shortfall!(Outcome.nothing_extracted)
      elsif result.partial?
        document.record_shortfall!(Outcome.partial_extraction(result))
      else
        document.update!(status: :processed)
      end
    end

    def record_failure(document, outcome)
      Rails.logger.error(
        "IndexJob failed for document #{document.id} " \
        "[stage=#{outcome.stage || 'none'} kind=#{outcome.kind}]: #{outcome.detail}"
      )
      document.record_failure!(outcome) if document.persisted?
    end

    # A clean conversion with no text is an empty document, recorded in `finish`.
    # A partial one with no text is Docling failing on everything it was given.
    def chunk(result)
      chunks = Chunker.new.chunk(result)
      raise NothingReadable, "extraction produced no text to chunk" if chunks.empty? && result.partial?

      chunks
    end

    # No wrapping transaction: embedding each chunk is a slow call. Clearing
    # first and marking `processed` last makes a re-run the recovery.
    def store(document, chunks)
      document.chunks.destroy_all
      chunks.each_with_index do |chunk, position|
        record = document.chunks.create!(
          position: position, content: chunk.content, markdown: chunk.markdown, structure: chunk.structure
        )
        stage(:embed) { embed(record) }
      end
    end

    def embed(chunk)
      chunk.embeddings.create!(
        vector: Embeddings::Embed.document(chunk.content),
        embedding_model: InferenceModel.active_embedding.name
      )
    end
  end
end
