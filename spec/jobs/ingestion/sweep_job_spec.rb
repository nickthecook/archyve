require "rails_helper"

RSpec.describe Ingestion::SweepJob do
  subject(:job) { described_class.new }

  let(:result) { job.perform }

  before { allow(Ingestion::Dispatch).to receive(:max_in_flight).and_return(0) }

  describe "#perform" do
    context "with a claim that was never submitted" do
      let!(:document) do
        create(:document, status: "converting", claimed_from_status: "pending",
          claimed_at: (described_class::UNSUBMITTED_AFTER + 1.minute).ago)
      end

      it "releases it" do
        result
        expect(document.reload).to have_attributes(status: "pending", claimed_at: nil)
      end
    end

    context "with a recent claim not yet submitted" do
      let!(:document) { create(:document, status: "converting", claimed_from_status: "pending", claimed_at: 1.minute.ago) }

      it "leaves it" do
        result
        expect(document.reload.status).to eq("converting")
      end
    end

    context "with a submitted task nobody has polled in a while" do
      let!(:document) do
        create(:document, status: "converting", docling_task_id: "task-1", claimed_at: 1.hour.ago,
          updated_at: (described_class::UNAWAITED_AFTER + 1.minute).ago)
      end

      it "starts a new chain of polls, retiring the old one" do
        expect { result }.to have_enqueued_job(Ingestion::AwaitJob).with(document, 1)
      end
    end

    context "with a document stuck indexing" do
      let!(:document) { create(:document, status: "indexing", updated_at: (described_class::UNINDEXED_AFTER + 1.minute).ago) }

      it "indexes it again" do
        expect { result }.to have_enqueued_job(Ingestion::IndexJob).with(document)
      end
    end
  end
end
