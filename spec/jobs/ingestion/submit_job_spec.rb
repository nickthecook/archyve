require "rails_helper"

RSpec.describe Ingestion::SubmitJob do
  subject(:job) { described_class.new }

  let(:result) { job.perform(document) }
  let(:client) { instance_double(Docling::Client, submit: Docling::Task.new(id: "task-1", status: "pending", position: 1)) }
  let(:claimed_from) { "pending" }
  let(:document) do
    create(:document, :with_file, status: "converting", claimed_from_status: claimed_from, claimed_at: 1.minute.ago,
      outcome_kind: "internal")
  end

  before { allow(Docling::Client).to receive(:new).and_return(client) }

  describe "#perform" do
    context "with a document that already has its file" do
      it "records the task" do
        result
        expect(document.reload).to have_attributes(docling_task_id: "task-1", status: "converting", outcome_kind: nil)
      end

      it "starts awaiting it" do
        expect { result }.to have_enqueued_job(Ingestion::AwaitJob).with(document, 0)
      end

      it "asks for OCR when the document wants it" do
        result
        expect(client).to have_received(:submit).with(anything, hash_including(ocr: true))
      end

      context "when the document's source has OCR turned off" do
        before { document.source.update!(ocr: false) }

        it "converts without it" do
          result
          expect(client).to have_received(:submit).with(anything, hash_including(ocr: false))
        end
      end

      context "when the source feeds a collection" do
        let(:collection) { create(:collection) }

        before { document.source.collections << collection }

        it "files it as a feed membership" do
          result
          expect(CollectionMembership.find_by(document:, collection:).origin).to eq("feed")
        end
      end

      context "when a person already filed it into a collection the source feeds" do
        let(:collection) { create(:collection) }

        before do
          document.source.collections << collection
          CollectionMembership.add(document:, collection:)
        end

        it "upgrades the membership to source-owned" do
          result
          expect(CollectionMembership.find_by(document:, collection:).origin).to eq("feed")
        end
      end
    end

    context "with a document that has never been fetched" do
      let(:source) { create(:folder_source, path: Dir.mktmpdir) }
      let(:document) do
        create(:document, source:, status: "converting", claimed_from_status: "pending", claimed_at: 1.minute.ago)
      end

      before { allow(document.source).to receive(:read).and_return("# Content") }

      after { FileUtils.remove_entry(source.path) }

      it "fetches it, even with no version wanted" do
        result
        expect(document.reload.file.download).to eq("# Content")
      end
    end

    context "with a newer version to fetch" do
      let(:source) { create(:folder_source, path: Dir.mktmpdir) }
      let(:document) do
        create(:document, source:, status: "converting", claimed_from_status: claimed_from, claimed_at: 1.minute.ago,
          wanted_version: "v2", source_version: "v1", source_metadata: { "checksum" => checksum })
      end
      let(:checksum) { "something else" }
      let(:fetch) { "# New\n\nContent." }

      before { allow(document.source).to receive(:read).and_return(fetch) }

      after { FileUtils.remove_entry(source.path) }

      it "attaches the fetched bytes" do
        result
        expect(document.reload.file.download).to eq(fetch)
      end

      it "remembers which version it fetched" do
        result
        expect(document.reload.fetched_version).to eq("v2")
      end

      it "leaves the version unsettled until it converts" do
        result
        expect(document.reload).to have_attributes(source_version: "v1", wanted_version: "v2")
      end

      context "when the bytes match what was last converted" do
        let(:claimed_from) { "processed" }
        let(:checksum) { Digest::SHA256.hexdigest(fetch) }

        it "doesn't submit" do
          result
          expect(client).not_to have_received(:submit)
        end

        it "settles the version and goes back to processed" do
          result
          expect(document.reload).to have_attributes(status: "processed", source_version: "v2", wanted_version: nil)
        end
      end

      context "when the endpoint asks us to slow down" do
        before { allow(document.source).to receive(:read).and_raise(Http::Throttled.new(30)) }

        it "gives the slot back" do
          result
          expect(document.reload).to have_attributes(status: "pending", claimed_at: nil)
        end

        it "refills the slot from elsewhere" do
          expect { result }.to have_enqueued_job(Ingestion::DispatchJob)
        end
      end

      context "when the fetch fails" do
        before { allow(document.source).to receive(:read).and_raise(Errno::ENOENT) }

        it "fails the document at the fetch stage" do
          expect { result }.to raise_error(Errno::ENOENT)
          expect(document.reload).to have_attributes(status: "failed", outcome_stage: "fetch")
        end

        it "leaves the version for the next scan to retry" do
          expect { result }.to raise_error(Errno::ENOENT)
          expect(document.reload).to have_attributes(source_version: "v1", wanted_version: nil)
        end
      end

      context "when the fetched file is too large" do
        before { allow(document.source).to receive(:read).and_raise(Ingestion::TooLarge, "larger than the limit") }

        it "fails the document as too large" do
          expect { result }.to raise_error(Ingestion::TooLarge)
          expect(document.reload).to have_attributes(status: "failed", outcome_kind: "too_large")
        end

        # Refetching it on every scan would only learn the same thing again.
        it "settles the version, so the next scan leaves it until it changes" do
          expect { result }.to raise_error(Ingestion::TooLarge)
          expect(document.reload).to have_attributes(source_version: "v2", retry_on_scan?: false)
        end
      end
    end

    context "when Docling is down" do
      before { allow(client).to receive(:submit).and_raise(Docling::Client::Unreachable, "refused") }

      it "gives the slot back" do
        result
        expect(document.reload).to have_attributes(status: "pending", claimed_at: nil)
      end

      it "doesn't redispatch into the same outage" do
        expect { result }.not_to have_enqueued_job(Ingestion::DispatchJob)
      end
    end

    context "when Docling refuses the file" do
      before { allow(client).to receive(:submit).and_raise(Docling::Client::ConversionFailed, "422") }

      it "fails the document at the extract stage" do
        expect { result }.to raise_error(Docling::Client::ConversionFailed)
        expect(document.reload).to have_attributes(status: "failed", outcome_kind: "conversion_rejected")
      end
    end

    context "when the claim was released and taken again while submitting" do
      before do
        allow(client).to receive(:submit) do
          document.class.where(id: document.id).update_all(claimed_at: Time.current)
          Docling::Task.new(id: "task-1", status: "pending", position: 1)
        end
      end

      it "leaves the newer claim alone" do
        result
        expect(document.reload.docling_task_id).to be_nil
      end
    end

    context "with a document that is no longer claimed" do
      let(:document) { create(:document, :with_file, status: "processed") }

      it "does nothing" do
        result
        expect(client).not_to have_received(:submit)
      end
    end
  end
end
