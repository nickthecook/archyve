module Ingestion
  # Nothing to index, and not because the document is empty: a partial
  # conversion where nothing survived, or a web page that fetched to nothing.
  # A clean conversion with no text is a shortfall, not this.
  class NothingReadable < StandardError; end
end
