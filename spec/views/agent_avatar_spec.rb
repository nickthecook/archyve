require "rails_helper"

RSpec.describe Views::AgentAvatar do
  subject(:component) { described_class.new(agent:, **options) }

  let(:agent) { build(:agent, name:, slug: "policy-bot") }
  let(:name) { "Policy Bot" }
  let(:options) { {} }

  describe "#initials" do
    it "takes the first letter of the first two words" do
      expect(component.initials).to eq("PB")
    end

    context "with more than two words" do
      let(:name) { "Human resources policy helper" }

      it "stops at two" do
        expect(component.initials).to eq("HR")
      end
    end

    context "with one word" do
      let(:name) { "archivist" }

      it "takes its first letter" do
        expect(component.initials).to eq("A")
      end
    end

    context "with punctuation between words" do
      let(:name) { "Archivist (copy)" }

      it "skips it" do
        expect(component.initials).to eq("AC")
      end
    end
  end

  describe "#call" do
    let(:result) { component.call }

    it "shows the initials on a tint" do
      expect(result).to include("PB").and match(/bg-avatar-\d/)
    end

    it "keeps its tint through a rename" do
      tint = result[/bg-avatar-\d/]
      agent.name = "Renamed"
      expect(described_class.new(agent:).call).to include(tint)
    end

    context "with a picture, when asked for the generated one" do
      let(:agent) { create(:agent, name:) }
      let(:options) { { generated: true } }

      before { agent.avatar.attach(fixture_file_upload("logo.png", "image/png")) }

      it "shows the initials" do
        expect(result).to include("PB")
        expect(result).not_to include("<img")
      end
    end
  end
end
