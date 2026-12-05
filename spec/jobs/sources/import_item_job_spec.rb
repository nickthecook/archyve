require "rails_helper"

RSpec.describe Sources::ImportItemJob do
  subject(:job) { described_class.new }

  let(:result) { job.perform(document, "v2") }
  let(:document) { create(:document, status: "processed", source_version: "v1") }

  describe "#perform" do
    it "records the version for dispatch to fetch" do
      result
      expect(document.reload.wanted_version).to eq("v2")
    end

    it "dispatches" do
      expect { result }.to have_enqueued_job(Ingestion::DispatchJob)
    end
  end
end
