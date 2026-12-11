require "rails_helper"

RSpec.describe Chat::Instructions do
  describe ".for" do
    subject(:prompt) { described_class.for(conversation) }

    let(:conversation) { create(:conversation, agent:) }
    let(:agent) { create(:agent, prompt: "You are the test agent.") }
    let(:archive_instructions) { Toolsets::Archive.new(conversation).instructions }
    let(:current_time) { "The time now is 14:05:09 UTC, December 10, 2026." }

    around { |example| travel_to(Time.utc(2026, 12, 10, 14, 5, 9)) { example.run } }

    it "opens with the agent's prompt" do
      expect(prompt).to start_with("You are the test agent.\n\n")
    end

    it "follows it with the archive toolset's instructions" do
      expect(prompt).to include("\n\n#{archive_instructions}")
    end

    it "ends with the current time" do
      expect(prompt).to end_with("#{archive_instructions}\n\n#{current_time}")
    end

    context "when the agent has no prompt" do
      let(:agent) { create(:agent, prompt: "") }

      it "starts with the toolset's instructions" do
        expect(prompt).to start_with(archive_instructions)
      end
    end

    context "when the agent has no toolsets" do
      let(:agent) { create(:agent, prompt: "You are the test agent.", toolset_keys: []) }

      it "is the agent's prompt and the current time" do
        expect(prompt).to eq("You are the test agent.\n\n#{current_time}")
      end
    end
  end
end
