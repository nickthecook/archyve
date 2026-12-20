class Document < ApplicationRecord
  belongs_to :source

  # The sync run that last created or updated this document. Optional: manually
  # uploaded documents never had one, and it is nullified when an old run is
  # pruned. It is what lets a run report its own processing progress.
  belongs_to :source_sync, optional: true

  # The run that last *saw* this document in its source, whether or not it
  # changed. Kept apart from `source_sync` because that one is what
  # SourceSync#documents hangs off, and stamping every unchanged document onto a
  # run would pull the whole archive into that run's pipeline meter. This is how
  # Sources::Sync decides what has vanished, so a scan split across several jobs
  # can still answer it.
  belongs_to :last_seen_sync, class_name: "SourceSync", optional: true

  # Raw bytes for the document. For manual_upload this is the user's file; other
  # sources attach whatever they fetched so the pipeline has one input shape.
  has_one_attached :file

  # Docling's JSON for the current file, so indexing can be retried or redone
  # without converting again.
  has_one_attached :extraction

  has_many :collection_memberships, dependent: :destroy
  has_many :collections, through: :collection_memberships
  has_many :chunks, -> { order(:position) }, dependent: :destroy

  # Lifecycle through the ingestion pipeline. `removed` = tombstoned (gone from source).
  enum :status, {
    pending: "pending",
    converting: "converting",
    indexing: "indexing",
    processed: "processed",
    failed: "failed",
    removed: "removed"
  }, default: "pending"

  # Bands the dispatcher drains lowest first; see "Ordering" in
  # docs/architecture.md.
  DISPATCH_PRIORITIES = { now: 0, scheduled: 10, background: 50 }.freeze

  # The statuses the pipeline won't move off on its own. This is what "still
  # working" means to anything watching a document — a live region polls until
  # everything it shows is settled, then stops.
  TERMINAL_STATUSES = %w[processed failed removed].freeze
  IN_FLIGHT_STATUSES = %w[pending converting indexing].freeze

  def settled? = TERMINAL_STATUSES.include?(status)
  def in_flight? = IN_FLIGHT_STATUSES.include?(status)

  validates :external_id, presence: true, uniqueness: { scope: :source_id }

  # The outcome vocabulary lives with the pipeline that produces it
  # (Ingestion::Outcome); the columns only refuse anything outside it, so a
  # typo can't reach a view that has no words for it. Both stay nullable — a
  # document that came through cleanly has nothing to say, and rows that failed
  # before any of this existed have nothing to say either.
  validates :outcome_kind, inclusion: { in: Ingestion::Outcome::KINDS }, allow_nil: true
  validates :outcome_stage, inclusion: { in: Ingestion::Outcome::STAGES }, allow_nil: true

  # "Unsorted": live documents in no collection. A derived view, not a real
  # collection — a removed (tombstoned) doc is gone from its source, so it isn't
  # unsorted, just dead.
  scope :unsorted, -> {
    where.not(status: "removed").where.not(id: CollectionMembership.active.select(:document_id))
  }

  # Separate questions, deliberately kept apart.
  #
  # **Retrievable** — what a query may draw on. Strictly through collections,
  # which is what the access model says: a document in no collection is in
  # nobody's corpus. This is the one that governs search, and chat when it
  # lands.
  scope :retrievable_by, ->(user) {
    next all if user.admin?

    in_collections(Collection.readable_by(user))
  }

  # Documents actively filed in any of `collections`, a relation.
  scope :in_collections, ->(collections) {
    where(id: CollectionMembership.active.where(collection_id: collections.select(:id)).select(:document_id))
  }

  # **Reachable** — what a person may open or download directly. Everything
  # retrievable, plus everything produced by a source they manage.
  #
  # That second clause is what makes /unsorted work: an unfiled document is in
  # no collection, so nothing retrieves it, but whoever manages the source that
  # produced it can still open it — and filing it is exactly what they are
  # there to do. It also covers your own uploads, since owning a source counts
  # as administering it.
  scope :reachable_by, ->(user) {
    next all if user.admin?
    next retrievable_by(user) unless user.at_least?(:curator)

    retrievable_by(user).or(where(source_id: Source.manageable_by(user).select(:id)))
  }

  # **Browsable** — what the management pages list: documents in collections
  # they edit, plus everything from sources they manage. A grant to use a
  # collection in chat doesn't put its documents here.
  scope :browsable_by, ->(user) {
    next all if user.admin?

    where(id: CollectionMembership.active
      .where(collection_id: Collection.manageable_by(user).select(:id))
      .select(:document_id))
      .or(where(source_id: Source.manageable_by(user).select(:id)))
  }

  # --- pipeline outcome ------------------------------------------------------

  # Forgets the last run's verdict: a stale diagnosis that outlives a reprocess
  # is worse than none at all, because it reads as current.
  def queue_for_processing!(band = :now)
    update!(status: :pending, dispatch_priority: DISPATCH_PRIORITIES.fetch(band),
      outcome_stage: nil, outcome_kind: nil, outcome_detail: nil)
  end

  def record_failure!(outcome) = record_outcome!(outcome, status: :failed)

  # Processed, with a caveat. The status is the honest one — the document is in
  # the archive and will be retrieved from — and the caveat rides alongside
  # rather than downgrading it.
  def record_shortfall!(outcome) = record_outcome!(outcome, status: :processed)

  # Came through with something missing: searchable, but not the whole
  # document. Distinct from `failed?`, and the distinction is the whole reason
  # these columns aren't called `failure_*`.
  def shortfall? = processed? && outcome_kind.present?

  # --- dispatch (see Ingestion::Dispatch) ------------------------------------

  UNCLAIMED = { claimed_at: nil, claimed_from_status: nil, docling_task_id: nil }.freeze

  # Docling has the file. The previous verdict was kept until now so a released
  # claim could restore it.
  def submitted!(task_id)
    update!(docling_task_id: task_id, outcome_stage: nil, outcome_kind: nil, outcome_detail: nil)
  end

  def release_claim! = update!(status: claimed_from_status || "pending", **UNCLAIMED)

  # In SQL so a newer version the scan wanted while this one was in flight
  # survives, and gets dispatched in turn.
  def settle_version!(version)
    return if version.nil?

    Document.where(id:).update_all(["source_version = :version, wanted_version = NULLIF(wanted_version, :version)",
                                    { version: }])
    reload
  end

  # Set when bytes are fetched; promoted to `checksum` once they convert, so the
  # unchanged-content check only ever compares against bytes that made it.
  def fetched_version = source_metadata["fetched_version"]
  def fetched_checksum = source_metadata["fetched_checksum"]

  # A verdict on the bytes themselves. Rescanning the same version can't
  # change it; anything else that failed is worth another try.
  FILE_VERDICTS = %w[too_large conversion_rejected conversion_stalled].freeze

  def retry_on_scan? = failed? && FILE_VERDICTS.exclude?(outcome_kind)

  # Whether to OCR this document when extracting it.
  #
  # Null is not "no" — it means "whatever the source says". That is what a
  # connector's documents want: change the source's setting, reprocess, and
  # they follow. A manual upload stores an explicit answer instead, because the
  # person uploading was asked one file at a time and their answer has to
  # survive a reprocess months later.
  def ocr?
    return false unless Source.ocr_allowed?

    ocr.nil? ? source.ocr? : ocr
  end

  def external_url = source.user_accessible_links? ? source.document_url(self) : nil

  # Not while in flight (see "Reprocessing a document in flight" in
  # docs/architecture.md), and never a tombstone: a removed document is gone
  # from its source, and re-ingesting it would undo that.
  def reprocessable? = (processed? || failed?) && file.attached?

  # The set form of `reprocessable?`, for the bulk path — asking each row
  # whether its file is attached is one query per document.
  scope :reprocessable, -> { where(status: %w[processed failed]).joins(:file_attachment) }

  # Whether deleting this actually removes it from the archive. A syncable source
  # re-creates its documents on the next scan, so there the deletion belongs at
  # the source; a tombstone has already left the source and won't come back.
  def purgeable? = removed? || !source.supports_sync?

  def self.unpurgeable_remedy(count)
    "remove #{count == 1 ? 'it' : 'them'} from that system and sync again"
  end

  # Live-update the show page as the pipeline advances. Broadcast synchronously
  # from whatever updated the status (the job), not *_later — see the streaming
  # notes in the architecture: async broadcasts race and arrive out of order.
  after_update_commit :broadcast_status_change, if: :saved_change_to_status?

  private

  def record_outcome!(outcome, status:)
    update!(
      status: status,
      outcome_stage: outcome.stage,
      outcome_kind: outcome.kind,
      outcome_detail: outcome.detail
    )
  end

  def broadcast_status_change
    broadcast_replace_to(
      self,
      target: ActionView::RecordIdentifier.dom_id(self),
      html: Views::Documents::Detail.new(document: self).call
    )
    broadcast_diagnostics_change
  end

  # The curator's panel rides a stream of its own, because the document's
  # shared stream reaches every reader who can open the page and what this
  # carries — raw error text naming hosts, models and paths — is not theirs to
  # read. A non-curator's page never renders the subscription, and Turbo signs
  # stream names, so it can't be joined by guessing one.
  #
  # Its own region, too, rather than a branch inside Detail: Detail is rendered
  # from here, inside a job, where there is no Current.user to ask `may?` about
  # — it would render as though nobody were looking.
  def broadcast_diagnostics_change
    broadcast_replace_to(
      self, :diagnostics,
      target: Views::Documents::Diagnostics.dom_id(self),
      html: Views::Documents::Diagnostics.new(document: self).call
    )
  end
end
