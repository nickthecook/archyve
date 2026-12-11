require "rails_helper"

RSpec.describe Sources::Sync do
  subject(:sync) { described_class.new(source) }

  let(:source) { create(:folder_source, path: root) }
  let(:root) { Dir.mktmpdir("archyve-sync-spec") }
  let(:result) { sync.call }

  def write(relative, content: "hello")
    absolute = File.join(root, relative)
    FileUtils.mkdir_p(File.dirname(absolute))
    File.write(absolute, content)
    absolute
  end

  # The version token the source currently reports for a file, so a spec can
  # set up a document that is genuinely up to date.
  def current_version(relative)
    source.each_item.find { |item| item.external_id == relative }.version
  end

  # Turn the source into one that honours the `resumable_scan?` contract: it
  # remembers what it has already handed over and picks up from there on the
  # next pass, rather than enumerating from the top.
  #
  # Two details are the contract rather than the fake. An item is marked taken
  # *before* it is yielded, and the cursor is persisted from an `ensure` —
  # because Sources::Sync stops a scan with `break`, which leaves `each_item`
  # immediately and would otherwise lose the very item that hit the budget. A
  # source that got either wrong would re-yield across passes and double-count
  # itself, which is what `resumable_scan?` defaulting to false protects
  # everything else from.
  def make_resumable(external_ids)
    items = external_ids.map do |id|
      Source::Item.new(external_id: id, version: "v1", title: id, content_type: "text/markdown")
    end

    allow(source).to receive(:resumable_scan?).and_return(true)
    allow(source).to receive(:each_item) do |&block|
      taken = source.state.fetch("taken", [])

      begin
        items.each do |item|
          next if taken.include?(item.external_id)

          taken << item.external_id
          block.call(item)
        end
      ensure
        source.update!(state: source.state.merge("taken" => taken))
      end
    end
  end

  after { FileUtils.remove_entry(root) if File.exist?(root) }

  describe "#call" do
    context "with a file the source has never seen" do
      before { write("new.md") }

      it "creates a document for it" do
        expect { result }.to change { source.documents.count }.from(0).to(1)
      end

      it "identifies the document by its path relative to the root" do
        result
        expect(source.documents.sole.external_id).to eq("new.md")
      end

      it "counts it as created" do
        expect(result.created_count).to eq(1)
      end

      it "wants its current version" do
        result
        expect(source.documents.sole.wanted_version).to eq(current_version("new.md"))
      end

      it "queues it in the scheduled band" do
        result
        expect(source.documents.sole.dispatch_priority).to eq(Document::DISPATCH_PRIORITIES[:scheduled])
      end

      it "leaves source_version unset until it converts" do
        result
        expect(source.documents.sole.source_version).to be_nil
      end

      it "attributes the document to the run" do
        expect(source.documents.sole.source_sync).to eq(result) if result
      end
    end

    context "with a file already ingested at its current version" do
      before do
        write("stable.md")
        create(:document, source: source, external_id: "stable.md",
          source_version: current_version("stable.md"), status: "processed")
      end

      it "counts it as unchanged" do
        expect(result.unchanged_count).to eq(1)
      end

      it "wants nothing new" do
        result
        expect(source.documents.sole.wanted_version).to be_nil
      end
    end

    context "with an item the source now describes differently, at an unchanged version" do
      before do
        write("moved.md")
        create(:document, source: source, external_id: "moved.md", path: "old/place",
          source_version: current_version("moved.md"), status: "processed")
      end

      it "still counts it as unchanged" do
        expect(result.unchanged_count).to eq(1)
      end

      # The point of writing the description on this branch: a Bookstack book
      # rename moves every page's path, and refetching all of them to discover
      # the bytes are identical is what a path-in-the-version-token scheme costs.
      it "rewrites the description without refetching the bytes" do
        result
        expect(source.documents.sole).to have_attributes(path: nil, wanted_version: nil)
      end
    end

    context "with a file whose version token has moved" do
      before do
        write("changed.md")
        create(:document, source: source, external_id: "changed.md",
          source_version: "stale-token", status: "processed")
      end

      it "counts it as updated" do
        expect(result.updated_count).to eq(1)
      end

      it "wants the new version" do
        result
        expect(source.documents.sole.wanted_version).to eq(current_version("changed.md"))
      end

      it "keeps it searchable on the old content meanwhile" do
        result
        expect(source.documents.sole).to have_attributes(status: "processed", source_version: "stale-token")
      end
    end

    describe "waking dispatch" do
      context "with several files the source has never seen" do
        before do
          write("one.md")
          write("two.md")
        end

        it "dispatches once for the pass" do
          expect { result }.to have_enqueued_job(Ingestion::DispatchJob).exactly(:once)
        end
      end

      context "with a file whose version token has moved" do
        before do
          write("changed.md")
          create(:document, source:, external_id: "changed.md", source_version: "stale-token", status: "processed")
        end

        it { expect { result }.to have_enqueued_job(Ingestion::DispatchJob).exactly(:once) }
      end

      context "with nothing new or changed" do
        before do
          write("stable.md")
          create(:document, source:, external_id: "stable.md",
            source_version: current_version("stable.md"), status: "processed")
        end

        it { expect { result }.not_to have_enqueued_job(Ingestion::DispatchJob) }
      end
    end

    context "with a document whose file is gone from the folder" do
      let!(:document) do
        create(:document, source: source, external_id: "deleted.md",
          source_version: "v1", status: "processed")
      end

      it "tombstones it" do
        result
        expect(document.reload.status).to eq("removed")
      end

      it "counts it as removed" do
        expect(result.removed_count).to eq(1)
      end

      it "destroys its chunks" do
        create(:chunk, document: document, position: 0)
        expect { result }.to change { document.chunks.count }.from(1).to(0)
      end
    end

    # Same drained pass, same stamps, same missing file — only the contract
    # differs. A crawl that never reached half a site must not read absence as
    # deletion.
    context "with a document whose file is gone, on a scan that is not authoritative" do
      let!(:document) do
        create(:document, source: source, external_id: "deleted.md",
          source_version: "v1", status: "processed")
      end

      before { allow(source).to receive(:authoritative_scan?).and_return(false) }

      it "leaves the document alone" do
        result
        expect(document.reload.status).to eq("processed")
      end

      it "counts nothing as removed" do
        expect(result.removed_count).to eq(0)
      end

      it "keeps its chunks" do
        create(:chunk, document: document, position: 0)
        expect { result }.not_to(change { document.chunks.count })
      end

      it "still completes the run" do
        expect(result.status).to eq("completed")
      end
    end

    # A document whose reconcile raised goes unstamped, which looks exactly like
    # "gone from the source" to the tombstone query. The run has to remember the
    # difference, and remember it somewhere that survives a pause.
    context "with an item whose reconcile raises" do
      let!(:document) do
        create(:document, source: source, external_id: "boom.md",
          source_version: "v1", status: "processed")
      end

      let(:exploding) do
        instance_double(Source::Item, external_id: "boom.md", version: "v2", skipped?: false)
      end

      before do
        allow(exploding).to receive(:title).and_raise(ArgumentError, "kaboom")
        allow(source).to receive(:each_item) { |&block| block.call(exploding) }
      end

      it "counts it as errored" do
        expect(result.failed_count).to eq(1)
      end

      it "leaves the document it failed on alone" do
        result
        expect(document.reload.status).to eq("processed")
      end

      it "keeps that document's chunks" do
        create(:chunk, document: document, position: 0)
        expect { result }.not_to(change { document.chunks.count })
      end

      it "records the failure against the run" do
        expect(result.items.failed.sole.external_id).to eq("boom.md")
      end

      it "records what went wrong" do
        expect(result.items.failed.sole.detail)
          .to include("error" => "ArgumentError", "message" => "kaboom")
      end

      it "still tombstones a document that is genuinely gone" do
        gone = create(:document, source: source, external_id: "deleted.md",
          source_version: "v1", status: "processed")
        result
        expect(gone.reload.status).to eq("removed")
      end
    end

    # The three buckets a document not stamped by a run can fall into. A source
    # that discovers its own items is the only one where the third is in doubt,
    # so it is stubbed here rather than reached through a crawl.
    describe "what absence is read as" do
      let!(:answered) do
        create(:document, source: source, external_id: "https://site/answered",
          source_version: "v1", status: "processed")
      end

      let!(:never_seen) do
        create(:document, source: source, external_id: "https://site/never-seen",
          source_version: "v1", status: "processed")
      end

      before do
        allow(source).to receive(:authoritative_scan?) { |run| run.items.inconclusive.none? }
        allow(source).to receive(:each_item) do |run|
          run.items.create!(external_id: "https://site/answered", disposition: answer, status_code: code)
          run.items.create!(external_id: "https://site/other", disposition: :ok, status_code: 200)
        end
      end

      context "when the source answered about one and nothing else failed" do
        let(:answer) { :not_found }
        let(:code) { 404 }

        it "tombstones the one it answered about" do
          result
          expect(answered.reload.status).to eq("removed")
        end

        # Nothing failed, so nothing could have been concealing it: not linked
        # from anywhere reachable is, for a discovering source, gone.
        it "tombstones the one it never saw" do
          result
          expect(never_seen.reload.status).to eq("removed")
        end

        it { expect(result.withheld_count).to eq(0) }
      end

      context "when the source gave no answer about one" do
        let(:answer) { :timeout }
        let(:code) { nil }

        it "leaves the one it has no answer about alone" do
          result
          expect(answered.reload.status).to eq("processed")
        end

        # The rule is blunt on purpose: a document never seen is
        # indistinguishable from one hidden behind the URL that timed out, so
        # the whole never-seen bucket is held back.
        it "leaves the one it never saw alone too" do
          result
          expect(never_seen.reload.status).to eq("processed")
        end

        it { expect(result.withheld_count).to eq(2) }
      end

      # The case that made the old whole-run gate wrong: a definite answer must
      # not be discarded because something unrelated failed.
      context "when one answered 404 and something else timed out" do
        let(:answer) { :not_found }
        let(:code) { 404 }

        before do
          allow(source).to receive(:each_item) do |run|
            run.items.create!(external_id: "https://site/answered", disposition: :not_found, status_code: 404)
            run.items.create!(external_id: "https://site/slow", disposition: :timeout)
          end
        end

        it "still tombstones the one that answered 404" do
          result
          expect(answered.reload.status).to eq("removed")
        end

        it "still holds back the one it never saw" do
          result
          expect(never_seen.reload.status).to eq("processed")
        end

        it { expect(result.withheld_count).to eq(1) }
      end
    end

    # Item rows are a scan's working set and the histogram is the durable
    # summary. A source that discovers its items writes one row per item, so
    # keeping them all would mean tens of millions of rows to answer "how did
    # last Tuesday's crawl go".
    context "with a source that records how each item resolved" do
      before do
        allow(source).to receive(:each_item) do |run|
          run.items.create!(external_id: "https://site/a", disposition: :ok, status_code: 200)
          run.items.create!(external_id: "https://site/b", disposition: :not_found, status_code: 404)
          run.items.create!(external_id: "https://site/c", disposition: :timeout)
        end
      end

      it "rolls the rows up onto the run" do
        expect(result.response_stats).to eq("200" => 1, "404" => 1, "timeout" => 1)
      end

      context "with containers the walk listed" do
        before do
          allow(source).to receive(:each_item) do |run|
            run.items.create!(external_id: "https://site/a", disposition: :ok, status_code: 200)
            run.items.create!(external_id: "folder:Policies", disposition: :listed)
          end
        end

        it "leaves them out of the roll-up" do
          expect(result.response_stats).to eq("200" => 1)
        end

        it "reaps them" do
          expect(result.items.pluck(:external_id)).to be_empty
        end
      end

      # A failure is a question about a document over time — "this page has
      # failed every scan for a week" — which the histogram cannot answer.
      it "reaps the cleanly resolved rows and keeps the rest" do
        expect(result.items.pluck(:external_id)).to eq(["https://site/c"])
      end
    end

    # A crawl stopped by its page allowance ends with a frontier still on the
    # table, and nothing resumes a terminal run's.
    context "with a source that leaves rows it never attempted" do
      before do
        allow(source).to receive(:each_item) do |run|
          run.items.create!(external_id: "https://site/a", disposition: :ok, status_code: 200)
          run.items.create!(external_id: "https://site/unvisited")
        end
      end

      it "reaps those too" do
        expect(result.items.pluck(:external_id)).to be_empty
      end
    end

    context "with a document whose last ingest failed" do
      let(:outcome_kind) { "unreachable" }

      before do
        write("broken.md")
        create(:document, source: source, external_id: "broken.md",
          source_version: current_version("broken.md"), status: "failed", outcome_kind:)
      end

      it "wants it again even though the version token is unchanged" do
        result
        expect(source.documents.sole.wanted_version).to eq(current_version("broken.md"))
      end

      it "counts it as updated" do
        expect(result.updated_count).to eq(1)
      end

      context "because Docling gave up on the file itself" do
        let(:outcome_kind) { "conversion_stalled" }

        it "leaves it until the file changes" do
          result
          expect(source.documents.sole.wanted_version).to be_nil
        end
      end
    end

    context "with a file the source reports but declines to ingest" do
      let(:oversized) do
        Source::Item.new(
          external_id: "huge.pdf", version: "v1", title: "huge.pdf",
          content_type: "application/pdf", skip_reason: "too big"
        )
      end

      before { allow(source).to receive(:each_item) { |&block| block.call(oversized) } }

      it "counts it as skipped" do
        expect(result.skipped_count).to eq(1)
      end

      it "does not create a document for it" do
        expect { result }.not_to change { source.documents.count }
      end
    end

    context "when a document's file is still there but has grown too large to ingest" do
      let(:oversized) do
        Source::Item.new(
          external_id: "grew.md", version: "v2", title: "grew.md",
          content_type: "text/markdown", skip_reason: "too big"
        )
      end
      let!(:document) do
        create(:document, source: source, external_id: "grew.md", source_version: "v1", status: "processed")
      end

      before { allow(source).to receive(:each_item) { |&block| block.call(oversized) } }

      it "leaves the existing document alone rather than tombstoning it" do
        result
        expect(document.reload.status).to eq("processed")
      end

      it "does not count it as removed" do
        expect(result.removed_count).to eq(0)
      end

      it "counts it as stale — the archive holds a version the source has moved past" do
        expect(result.stale_count).to eq(1)
      end

      it "does not count it as skipped, which would imply we don't have it" do
        expect(result.skipped_count).to eq(0)
      end

      it "does not record the version it could not ingest" do
        result
        expect(document.reload.source_version).to eq("v1")
      end
    end

    context "when a document is up to date but its file is now uningestable" do
      let(:oversized) do
        Source::Item.new(
          external_id: "frozen.md", version: "v1", title: "frozen.md",
          content_type: "text/markdown", skip_reason: "too big"
        )
      end

      before do
        create(:document, source: source, external_id: "frozen.md", source_version: "v1", status: "processed")
        allow(source).to receive(:each_item) { |&block| block.call(oversized) }
      end

      it "counts it as unchanged, because the document still matches the source" do
        expect(result.unchanged_count).to eq(1)
      end

      it "is not stale" do
        expect(result.stale_count).to eq(0)
      end
    end

    # The payoff of never writing a skipped item's version: raising the limit
    # later makes the file look changed again, so it gets picked up.
    context "when a previously skipped file becomes ingestable again" do
      let!(:document) do
        create(:document, source: source, external_id: "big.md", source_version: "v1", status: "processed")
      end

      before do
        write("big.md", content: "now within the limit")
        allow(source).to receive(:each_item).and_call_original
      end

      it "wants it again" do
        result
        expect(document.reload.wanted_version).to eq(current_version("big.md"))
      end

      it "counts it as updated" do
        expect(result.updated_count).to eq(1)
      end
    end

    context "with a tombstoned document whose file has come back" do
      before do
        write("restored.md")
        create(:document, source: source, external_id: "restored.md",
          source_version: current_version("restored.md"), status: "removed")
      end

      it "queues it again even though the version token is unchanged" do
        result
        expect(source.documents.sole).to have_attributes(status: "pending", wanted_version: current_version("restored.md"))
      end

      it "counts it as updated" do
        expect(result.updated_count).to eq(1)
      end
    end

    context "when a removed document was fed into a collection by this source" do
      let(:collection) { create(:collection) }
      let(:document) do
        create(:document, source: source, external_id: "gone.md", status: "processed")
      end

      before { CollectionMembership.feed!(document: document, collection: collection) }

      it "retracts the feed membership" do
        result
        expect(CollectionMembership.find_by(document: document, collection: collection)).not_to be_active
      end
    end

    context "when a removed document was filed into a collection by a person" do
      let(:collection) { create(:collection) }
      let(:document) do
        create(:document, source: source, external_id: "gone.md", status: "processed")
      end

      before { CollectionMembership.add(document: document, collection: collection) }

      it "leaves the manual membership alone" do
        result
        expect(CollectionMembership.find_by(document: document, collection: collection)).to be_active
      end
    end

    context "when one item fails and others are fine" do
      # An item the source reports but that cannot become a Document — here
      # because it carries no external_id, the one thing every source must
      # supply. Reconciling it raises, which is the case this context is about.
      let(:broken) do
        Source::Item.new(external_id: "", version: "v1", title: "broken", content_type: "text/plain")
      end

      before do
        write("good.md")
        good = source.each_item.to_a
        allow(source).to receive(:each_item) do |&block|
          good.each(&block)
          block.call(broken)
        end
      end

      it "still creates the healthy document" do
        result
        expect(source.documents.pluck(:external_id)).to eq(["good.md"])
      end

      it "counts the failure" do
        expect(result.failed_count).to eq(1)
      end

      it "does not tombstone the item it failed to read" do
        expect(result.removed_count).to eq(0)
      end
    end

    context "with a successful scan" do
      before { write("a.md") }

      it "marks the run completed" do
        expect(result.status).to eq("completed")
      end

      it "records when it finished" do
        expect(result.finished_at).to be_present
      end

      it "stamps the source's last_synced_at" do
        expect { result }.to change { source.reload.last_synced_at }.from(nil)
      end
    end

    describe "stamping what the scan saw" do
      context "with a file the source has never seen" do
        before { write("new.md") }

        it "stamps the run on the document it created" do
          run = result
          expect(source.documents.sole.last_seen_sync).to eq(run)
        end
      end

      context "with a file already ingested at its current version" do
        let!(:document) do
          write("stable.md")
          create(:document, source: source, external_id: "stable.md",
            source_version: current_version("stable.md"), status: "processed")
        end

        # The branch almost every document takes on almost every scan. An
        # unstamped document is a tombstoned one.
        it "stamps the run even though nothing about the document changed" do
          result
          expect(document.reload.last_seen_sync).to eq(result)
        end
      end

      context "with a document the source reports but declines to ingest" do
        let(:oversized) do
          Source::Item.new(external_id: "grew.md", version: "v2", title: "grew.md",
            content_type: "text/markdown", skip_reason: "too big")
        end
        let!(:document) do
          create(:document, source: source, external_id: "grew.md", source_version: "v1", status: "processed")
        end

        before { allow(source).to receive(:each_item) { |&block| block.call(oversized) } }

        it "stamps it, so tightening a limit cannot tombstone it" do
          result
          expect(document.reload.last_seen_sync).to eq(result)
        end
      end

      context "with a document no scan has ever stamped" do
        let!(:document) do
          create(:document, source: source, external_id: "ancient.md", source_version: "v1",
            status: "processed", last_seen_sync: nil)
        end

        # `where.not(last_seen_sync_id: run.id)` would silently spare these:
        # NULL <> 5 is NULL, not true.
        it "tombstones it rather than passing over the null" do
          result
          expect(document.reload.status).to eq("removed")
        end
      end
    end

    describe "a scan that runs out of budget" do
      before do
        write("one.md")
        write("two.md")
        stub_const("#{described_class}::BUDGET", 0.seconds)
      end

      context "with a source that cannot resume where it left off" do
        it "is never interrupted, however long it takes" do
          expect(result.status).to eq("completed")
        end

        it "reports every item" do
          expect(result.found_count).to eq(2)
        end
      end

      context "with a source that can resume" do
        before { make_resumable(%w[one.md two.md]) }

        it "pauses the run rather than completing it" do
          expect(result.status).to eq("paused")
        end

        it "stops after the item that exhausted the budget" do
          expect(result.found_count).to eq(1)
        end

        it "leaves finished_at unset" do
          expect(result.finished_at).to be_nil
        end

        it "records the counts it got to" do
          expect(result.created_count).to eq(1)
        end

        it "does not stamp last_synced_at, which would idle the source mid-scan" do
          result
          expect(source.reload.last_synced_at).to be_nil
        end

        it "tombstones nothing — it has only seen part of the source" do
          create(:document, source: source, external_id: "vanished.md", status: "processed")
          expect(result.removed_count).to eq(0)
        end

        it "leaves a document it has not reached yet alone" do
          document = create(:document, source: source, external_id: "vanished.md", status: "processed")
          result
          expect(document.reload.status).to eq("processed")
        end
      end
    end

    describe "a Sync now" do
      subject(:sync) { described_class.new(source, trigger: :manual) }

      before { write("new.md") }

      it "records how it was started" do
        expect(result).to be_triggered_manual
      end

      it "queues what it finds ahead of scheduled work" do
        result
        expect(source.documents.sole.dispatch_priority).to eq(Document::DISPATCH_PRIORITIES[:now])
      end
    end

    describe "a scheduled scan reaching a document a Sync now already queued" do
      before do
        write("queued.md")
        create(:document, source:, external_id: "queued.md", status: "pending",
          wanted_version: current_version("queued.md"), dispatch_priority: Document::DISPATCH_PRIORITIES[:now])
      end

      it "leaves it at the front" do
        result
        expect(source.documents.sole.dispatch_priority).to eq(Document::DISPATCH_PRIORITIES[:now])
      end
    end

    describe "counts while a pass is still running" do
      subject(:observed) do
        seen = []

        allow(source).to receive(:each_item) do |&block|
          %w[one.md two.md three.md].each do |id|
            block.call(Source::Item.new(external_id: id, version: "v1", title: id,
              content_type: "text/markdown"))
            seen << source.syncs.sole.reload.found_count
          end
        end

        sync.call
        seen
      end

      before { stub_const("#{described_class}::PROGRESS_INTERVAL", 0.seconds) }

      # Lags the scan by one item, because the same statement that writes the
      # tally is the one that asks whether this pass is still the live one, and
      # that question is worth asking before reconciling rather than after.
      # Immaterial over a crawl; the point is that the number moves at all
      # rather than sitting at zero until the pass ends.
      it "persists the tally as it goes" do
        expect(observed).to eq([0, 1, 2])
      end

      it "still writes the final tally when the pass ends" do
        observed
        expect(source.syncs.sole.found_count).to eq(3)
      end
    end

    # The window the sweeper cannot see: a pass wedged inside #each_item reports
    # no progress, gets retired as stalled, and wakes to find its source already
    # due again and its semaphore expired — so a second pass may be underway.
    describe "a scan that is retired while it is still working" do
      before do
        write("one.md")
        write("two.md")

        # Heartbeat on every item, so the retirement is noticed on the next one.
        stub_const("#{described_class}::PROGRESS_INTERVAL", 0.seconds)

        # Stand in for the sweeper: retire the run the moment it is created.
        allow(source.syncs).to receive(:create!).and_wrap_original do |original, *args|
          original.call(*args).tap { |run| run.update!(status: "failed", finished_at: Time.current) }
        end
      end

      it "stands down rather than finishing the run" do
        expect(result.status).to eq("failed")
      end

      it "leaves the sweeper's verdict alone rather than writing its own counts" do
        expect(result.found_count).to eq(0)
      end

      it "does not stamp last_synced_at" do
        result
        expect(source.reload.last_synced_at).to be_nil
      end

      it "tombstones nothing — a second pass may be reconciling the same source" do
        document = create(:document, source: source, external_id: "vanished.md", status: "processed")
        result
        expect(document.reload.status).to eq("processed")
      end

      it "stops writing documents immediately" do
        expect { result }.not_to change { source.documents.count }
      end
    end

    # A walk through folders with nothing eligible in them yields nothing, so
    # the per-item checks alone would never see it.
    describe "a source checking in between items" do
      let(:checked_in) { [] }

      before do
        allow(source).to receive(:resumable_scan?).and_return(true)
        allow(source).to receive(:each_item) do |run, &block|
          run.checkpoint!
          checked_in << true
          block.call(Source::Item.new(external_id: "one.md", version: "v1", title: "one.md",
            content_type: "text/markdown"))
        end
      end

      context "when the budget has run out" do
        before { stub_const("#{described_class}::BUDGET", 0.seconds) }

        it "pauses there" do
          expect(result.status).to eq("paused")
        end

        it "stops the source before its next item" do
          expect(result.found_count).to eq(0)
        end
      end

      context "when the run has been retired" do
        before do
          stub_const("#{described_class}::PROGRESS_INTERVAL", 0.seconds)
          allow(source.syncs).to receive(:create!).and_wrap_original do |original, *args|
            original.call(*args).tap { |run| run.update!(status: "failed", finished_at: Time.current) }
          end
        end

        it "stands down there" do
          result
          expect(checked_in).to be_empty
        end
      end

      context "with budget to spare" do
        it "carries on" do
          expect(result.found_count).to eq(1)
        end
      end
    end

    describe "resuming a paused scan" do
      subject(:resumed) { described_class.new(source.reload).call }

      let!(:first_pass) do
        make_resumable(%w[one.md two.md])
        stub_const("#{described_class}::BUDGET", 0.seconds)
        sync.call
      end

      before { stub_const("#{described_class}::BUDGET", 15.minutes) }

      it "picks up the paused run instead of opening a new one" do
        expect(resumed).to eq(first_pass)
      end

      it "leaves the source with exactly one run" do
        resumed
        expect(source.syncs.count).to eq(1)
      end

      it "completes it once the source runs out of items" do
        expect(resumed.status).to eq("completed")
      end

      it "accumulates counts across both passes rather than reporting the last one" do
        expect(resumed.found_count).to eq(2)
      end

      it "stamps last_synced_at now that the scan is over" do
        resumed
        expect(source.reload.last_synced_at).to be_present
      end

      it "tombstones what the completed pass never saw" do
        document = create(:document, source: source, external_id: "vanished.md", status: "processed")
        resumed
        expect(document.reload.status).to eq("removed")
      end

      # The documents the first pass stamped are stamped with this same run, so
      # resuming must not read them as vanished.
      it "keeps the documents the earlier pass reconciled" do
        resumed
        expect(source.documents.where(status: "removed")).to be_empty
      end
    end

    context "when the endpoint throttles the scan" do
      before do
        write("one.md")
        allow(source).to receive(:each_item) do |&block|
          block.call(Source::Item.new(external_id: "one.md", version: "v1", title: "one.md",
            content_type: "text/markdown"))
          raise Http::Throttled, 30
        end
      end

      context "with a source that cannot resume where it left off" do
        it "fails the run" do
          expect { result }.to raise_error(Http::Throttled)
          expect(source.syncs.sole.status).to eq("failed")
        end
      end

      context "with a source that can resume" do
        before { allow(source).to receive(:resumable_scan?).and_return(true) }

        it "pauses the run to wait out the throttle" do
          expect(result.status).to eq("paused")
        end

        it "keeps the counts it got to" do
          expect(result.created_count).to eq(1)
        end

        it "tombstones nothing" do
          create(:document, source:, external_id: "unreached.md", status: "processed")
          expect(result.removed_count).to eq(0)
        end
      end
    end

    context "when the folder cannot be read at all" do
      before do
        allow(source).to receive(:each_item).and_raise(Errno::ENOENT, "no such directory")
      end

      it "re-raises so the job records a failure" do
        expect { result }.to raise_error(Errno::ENOENT)
      end

      it "marks the run failed" do
        expect { result }.to raise_error(Errno::ENOENT)
        expect(source.syncs.sole.status).to eq("failed")
      end

      it "records the error" do
        expect { result }.to raise_error(Errno::ENOENT)
        expect(source.syncs.sole.error).to include("Errno::ENOENT")
      end

      it "still stamps last_synced_at so the scheduler waits out the interval" do
        expect { result }.to raise_error(Errno::ENOENT)
        expect(source.reload.last_synced_at).to be_present
      end
    end
  end
end
