require "rails_helper"

RSpec.describe Ingestion::Dispatch do
  subject(:dispatch) { described_class.new }

  let(:result) { dispatch.call }
  let(:max_in_flight) { 2 }
  let(:source) { create(:source) }
  let(:other_source) { create(:source) }

  before { allow(described_class).to receive(:max_in_flight).and_return(max_in_flight) }

  describe "#call" do
    context "with nothing awaiting dispatch" do
      before { create(:document, source:, status: "processed") }

      it { expect(result).to be_empty }
    end

    context "with more pending documents than free slots" do
      let!(:documents) { create_list(:document, 3, source:) }

      it "claims only as many as fit" do
        expect(result).to eq(documents.first(2))
      end

      it "marks them converting" do
        result
        expect(documents.first.reload).to have_attributes(status: "converting", claimed_from_status: "pending")
      end
    end

    context "with the window already full" do
      before do
        create_list(:document, 2, source:, status: "converting")
        create(:document, source:)
      end

      it { expect(result).to be_empty }
    end

    context "with a processed document the scan wants a newer version of" do
      let!(:document) { create(:document, source:, status: "processed", wanted_version: "v2") }

      it "claims it, remembering it was processed" do
        result
        expect(document.reload).to have_attributes(status: "converting", claimed_from_status: "processed")
      end
    end

    context "with a document still indexing a newer version is wanted for" do
      before { create(:document, source:, status: "indexing", wanted_version: "v2") }

      it { expect(result).to be_empty }
    end

    context "with documents in different bands" do
      let!(:background) { create(:document, source:, dispatch_priority: Document::DISPATCH_PRIORITIES[:background]) }
      let!(:now) { create(:document, source:, dispatch_priority: Document::DISPATCH_PRIORITIES[:now]) }
      let(:max_in_flight) { 1 }

      it "takes the lower band first, whatever its age" do
        expect(result).to eq([now])
      end
    end

    context "with one source queued ahead of another" do
      let!(:first) { create_list(:document, 2, source:) }
      let!(:second) { create(:document, source: other_source) }

      it "takes one from each" do
        expect(result).to contain_exactly(first.first, second)
      end
    end

    context "with one source already holding a slot" do
      let!(:waiting) { create(:document, source:) }
      let!(:other) { create(:document, source: other_source) }
      let(:max_in_flight) { 2 }

      before { create(:document, source:, status: "converting") }

      it "gives the free slot to the source with nothing in flight" do
        expect(result).to eq([other])
      end
    end

    context "with a Sync now behind another source's scheduled backlog" do
      let!(:scheduled) { create_list(:document, 2, source:) }
      let!(:sync_now) { create(:document, source: other_source, dispatch_priority: Document::DISPATCH_PRIORITIES[:now]) }
      let(:max_in_flight) { 1 }

      it "goes ahead of round-robin" do
        expect(result).to eq([sync_now])
      end
    end

    context "with a source whose endpoint is throttled" do
      let(:source) { create(:bookstack_source) }
      let!(:unthrottled) { create(:document, source: other_source) }

      before do
        source.endpoint.throttle_for!(60)
        create(:document, source:)
      end

      it "skips it" do
        expect(result).to eq([unthrottled])
      end
    end
  end
end
