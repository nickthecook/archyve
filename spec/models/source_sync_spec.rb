require "rails_helper"

RSpec.describe SourceSync do
  subject(:sync) { create(:source_sync, source: source) }

  let(:source) { create(:folder_source, path: root) }
  let(:root) { Dir.mktmpdir("archyve-source-sync-spec") }

  after { FileUtils.remove_entry(root) if File.exist?(root) }

  describe "#pipeline_statuses" do
    let(:result) { sync.pipeline_statuses }

    context "with documents in several states" do
      before do
        create(:document, source: source, source_sync: sync, status: "processed")
        create(:document, source: source, source_sync: sync, status: "processed")
        create(:document, source: source, source_sync: sync, status: "pending")
      end

      it "counts them by status" do
        expect(result).to eq({ "processed" => 2, "pending" => 1 })
      end
    end

    context "with documents from a different run" do
      before do
        create(:document, source: source, source_sync: sync, status: "processed")
        create(:document, source: source, source_sync: create(:source_sync, source: source),
          status: "failed")
      end

      it "counts only its own" do
        expect(result).to eq({ "processed" => 1 })
      end
    end

    # A scan that moves files between directories creates as many documents as it
    # tombstones. The tombstoned ones point at this run too, but were never given
    # to the pipeline, so counting them strands the progress bar half-empty.
    context "with documents this run tombstoned" do
      before do
        3.times { create(:document, source: source, source_sync: sync, status: "processed") }
        3.times { create(:document, source: source, source_sync: sync, status: "removed") }
      end

      it "counts only the documents it put through the pipeline" do
        expect(result).to eq({ "processed" => 3 })
      end
    end
  end

  describe "#processing_finished?" do
    let(:result) { sync.processing_finished? }

    context "when every document has been processed" do
      before { create(:document, source: source, source_sync: sync, status: "processed") }

      it { expect(result).to be(true) }
    end

    context "when a document is still queued" do
      before { create(:document, source: source, source_sync: sync, status: "pending") }

      it { expect(result).to be(false) }
    end

    context "when a document is mid-pipeline" do
      before { create(:document, source: source, source_sync: sync, status: "processing") }

      it { expect(result).to be(false) }
    end

    context "when a document failed" do
      before { create(:document, source: source, source_sync: sync, status: "failed") }

      it "counts as finished — failure is an outcome, not work in progress" do
        expect(result).to be(true)
      end
    end
  end

  describe "#backlogged?" do
    let(:result) { sync.backlogged? }

    before { stub_const("SourceSync::BACKLOG_LIMIT", 2) }

    context "with fewer documents in the pipeline than the limit" do
      before { create(:document, source: source, source_sync: sync, status: "pending") }

      it { expect(result).to be(false) }
    end

    context "with the limit reached" do
      before do
        create(:document, source: source, source_sync: sync, status: "pending")
        create(:document, source: source, source_sync: sync, status: "processing")
      end

      it { expect(result).to be(true) }
    end

    context "with the limit reached only by finished documents" do
      before { create_list(:document, 2, source: source, source_sync: sync, status: "processed") }

      it { expect(result).to be(false) }
    end

    context "with the limit reached only by counting a document stuck processing" do
      before do
        create(:document, source: source, source_sync: sync, status: "pending")
        create(:document, source: source, source_sync: sync, status: "processing",
          updated_at: (SourceSync::STALL_AFTER + 1.minute).ago)
      end

      it { expect(result).to be(false) }
    end

    context "with the limit reached by documents queued longer than STALL_AFTER" do
      before do
        create_list(:document, 2, source: source, source_sync: sync, status: "pending",
          updated_at: (SourceSync::STALL_AFTER + 1.minute).ago)
      end

      it { expect(result).to be(true) }
    end
  end

  describe "#duration" do
    context "with a finished run" do
      subject(:sync) do
        create(:source_sync, source: source, started_at: 10.seconds.ago, finished_at: Time.current)
      end

      it { expect(sync.duration).to be_within(1).of(10) }
    end

    context "with a run still going" do
      subject(:sync) { create(:source_sync, source: source, finished_at: nil) }

      it { expect(sync.duration).to be_nil }
    end
  end

  describe "#finished?" do
    context "with a completed run" do
      subject(:sync) { create(:source_sync, source: source, status: "completed") }

      it { expect(sync).to be_finished }
    end

    context "with a failed run" do
      subject(:sync) { create(:source_sync, source: source, status: "failed") }

      it { expect(sync).to be_finished }
    end

    context "with a run paused between passes" do
      subject(:sync) { create(:source_sync, source: source, status: "paused", finished_at: nil) }

      it "is not finished — the scan has not reached the end of its source" do
        expect(sync).not_to be_finished
      end
    end
  end

  describe "#stalled?" do
    context "with a running run that last reported long ago" do
      subject(:sync) do
        create(:source_sync, source: source, status: "running", last_progress_at: 2.hours.ago)
      end

      it { expect(sync).to be_stalled }
    end

    # The distinction the whole column exists for: a resumable scan is
    # legitimately hours old and still advancing every pass.
    context "with a long-running run that reported progress recently" do
      subject(:sync) do
        create(:source_sync, source: source, status: "running", started_at: 6.hours.ago,
          last_progress_at: 1.minute.ago)
      end

      it { expect(sync).not_to be_stalled }
    end

    context "with a paused run that nothing has resumed" do
      subject(:sync) do
        create(:source_sync, source: source, status: "paused", finished_at: nil,
          last_progress_at: 2.hours.ago)
      end

      it { expect(sync).to be_stalled }
    end

    context "with a run that never recorded progress at all" do
      subject(:sync) do
        create(:source_sync, source: source, status: "running", started_at: 2.hours.ago,
          last_progress_at: nil)
      end

      it "falls back to when it started" do
        expect(sync).to be_stalled
      end
    end

    context "with an old run that completed" do
      subject(:sync) do
        create(:source_sync, source: source, status: "completed", started_at: 2.hours.ago,
          finished_at: 2.hours.ago)
      end

      it { expect(sync).not_to be_stalled }
    end
  end

  describe ".stalled" do
    context "with a run that started long ago and never reported back" do
      let!(:sync) { create(:source_sync, source: source, status: "running", started_at: 2.hours.ago) }

      it { expect(described_class.stalled).to include(sync) }
    end

    context "with a run that started recently" do
      let!(:sync) { create(:source_sync, source: source, status: "running", started_at: 1.minute.ago) }

      it { expect(described_class.stalled).not_to include(sync) }
    end

    context "with a paused run that nothing has resumed" do
      let!(:sync) do
        create(:source_sync, source: source, status: "paused", finished_at: nil,
          last_progress_at: 2.hours.ago)
      end

      it { expect(described_class.stalled).to include(sync) }
    end

    context "with a long-running run still reporting progress" do
      let!(:sync) do
        create(:source_sync, source: source, status: "running", started_at: 6.hours.ago,
          last_progress_at: 1.minute.ago)
      end

      it { expect(described_class.stalled).not_to include(sync) }
    end

    context "with an old run that completed" do
      let!(:sync) do
        create(:source_sync, source: source, status: "completed", started_at: 2.hours.ago,
          finished_at: 2.hours.ago)
      end

      it { expect(described_class.stalled).not_to include(sync) }
    end
  end
end
