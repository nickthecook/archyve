require "rails_helper"

RSpec.describe Build do
  before do
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with("ARCHYVE_VERSION", nil).and_return(version)
    allow(ENV).to receive(:fetch).with("ARCHYVE_REVISION", nil).and_return(revision)
  end

  describe ".label" do
    subject(:label) { described_class.label }

    context "when built from a tag" do
      let(:version) { "v1.3.0" }
      let(:revision) { "3db276a0c1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6" }

      it "is the tag and the short revision" do
        expect(label).to eq("v1.3.0 (3db276a)")
      end
    end

    context "when run from a checkout" do
      let(:version) { nil }
      let(:revision) { nil }

      it "says so" do
        expect(label).to eq("development")
      end
    end

    context "when the build args were passed empty" do
      let(:version) { "" }
      let(:revision) { "" }

      it "treats them as unset" do
        expect(label).to eq("development")
      end
    end
  end
end
