# frozen_string_literal: true

# The live region of a document's show page: status + chunks. Kept helper-free
# (dom_id computed directly, no route/view helpers) so the Document model can
# render it to a string and broadcast it over Turbo Streams when status changes.
class Views::Documents::Detail < Components::Base
  def initialize(document:)
    @document = document
  end

  def view_template
    div(
      id: ActionView::RecordIdentifier.dom_id(@document),
      data: progress_data(
        terminal: @document.settled?,
        also: [Views::Documents::Diagnostics.dom_id(@document)],
        controller: "progress chunk-highlight"
      ).merge(in_flight: @document.in_flight?.to_s)
    ) do
      div(class: "flex items-center gap-3 mb-6") do
        render Views::Documents::StatusBadge.new(status: @document.status, shortfall: @document.shortfall?)
        note
      end

      outcome_note if @document.failed? || @document.shortfall?
      chunks if @document.processed?
    end
  end

  private

  NOTES = {
    "pending" => "Waiting its turn to be converted…",
    "converting" => "Converting…",
    "indexing" => "Chunking and embedding…"
  }.freeze

  def note
    if @document.in_flight?
      span(class: "text-sm text-muted") { NOTES.fetch(@document.status) }
    elsif @document.processed?
      count = @document.chunks.size
      span(class: "text-sm text-muted") { "#{count} #{'chunk'.pluralize(count)}" }
    end
  end

  # What a reader is told: one sentence, in terms of what happened to *their*
  # document. The facts behind it — which stage, which service, the raw error —
  # are the curator's, and live in Views::Documents::Diagnostics.
  #
  # Keyed on outcome_kind rather than composed from it so each sentence can be
  # written rather than assembled; "couldn't be read" and "didn't respond" are
  # different news, not different nouns in one template.
  SENTENCES = {
    "missing_file" => "The file behind this document is missing, so there was nothing to process.",
    "too_large" => "This file is larger than Archyve accepts, so it wasn't processed.",
    "unreachable" => "A service Archyve depends on didn't respond, so this couldn't be processed.",
    "conversion_rejected" => "No text could be read from this file — it may be corrupt, empty, or in a format Archyve can't open.",
    "conversion_stalled" => "Conversion never finished — it ran too long, or the converter kept stopping partway through.",
    "not_configured" => "Archyve isn't set up to index documents yet, so this couldn't be processed.",
    "dimension_mismatch" => "The embedding model returned something Archyve couldn't store.",
    # The one that isn't bad news. Says what is missing *and* what still works,
    # because a reader searching this document needs to know their results are
    # real but incomplete — not that the document is broken.
    "partial_extraction" => "Part of this document couldn't be read. What did come through is searchable; the rest is missing.",
    "nothing_extracted" => "No text was found in this document. It's in the archive, but there is nothing in it to search."
  }.freeze

  # Covers `internal` and, just as importantly, documents that failed before any
  # of this was recorded.
  UNCLASSIFIED = "Processing failed.".freeze

  # Red for a document that isn't here, amber for one that is here with a piece
  # missing — the reader's cue that the second is still worth reading.
  def outcome_note
    tone = @document.failed? ? "text-danger-fg" : "text-warn-fg"
    p(class: "text-sm #{tone}") { SENTENCES.fetch(@document.outcome_kind, UNCLASSIFIED) }
  end

  def chunks
    div(class: "space-y-4") do
      @document.chunks.order(:position).each { |chunk| chunk_card(chunk) }
    end
  end

  def chunk_card(chunk)
    breadcrumb = Array(chunk.structure["heading_path"]).join(" › ")
    # id + scroll margin so a search result or a chat citation can deep-link
    # straight to this chunk. (The flash on arrival is done in JS — see
    # chunk_highlight_controller — because Turbo's pushState navigation doesn't
    # trigger the CSS :target pseudo-class.)
    article(
      id: chunk.anchor,
      class: "scroll-mt-6 rounded-lg border border-line bg-ink/40 p-4"
    ) do
      header(class: "mb-2 flex items-center justify-between gap-3") do
        span(class: "text-xs font-semibold uppercase tracking-wide text-faint") { "Chunk #{chunk.position + 1}" }
        span(class: "text-xs text-faint truncate") { breadcrumb } if breadcrumb.present?
      end
      body(chunk)
    end
  end

  # `content` is shaped for the embedding and the model's prompt, breadcrumb and
  # all; `markdown` is the same blocks put back the way the document had them.
  # Chunks stored before that column existed have none, and show what they have.
  def body(chunk)
    if chunk.markdown.present?
      div(class: "answer text-sm leading-relaxed text-muted") { raw safe(Markdown.to_html(chunk.markdown)) }
    else
      pre(class: "whitespace-pre-wrap break-words font-sans text-sm leading-relaxed text-muted") { chunk.content }
    end
  end
end
