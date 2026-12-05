require "rails_helper"

RSpec.describe ProcessDocumentJob do
  subject(:job) { described_class.new }

  let(:result) { job.perform(create(:document, :with_file)) }

  describe "#perform" do
    it "leaves the document to dispatch" do
      expect { result }.to have_enqueued_job(Ingestion::DispatchJob)
    end
  end
end
