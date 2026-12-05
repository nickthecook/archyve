module Ingestion
  # Docling took the file and never gave a verdict: it sat queued past
  # DOCLING_QUEUE_TIMEOUT, ran past DOCLING_CONVERSION_TIMEOUT, or lost the task
  # more times than we retry.
  class ConversionStalled < StandardError; end
end
