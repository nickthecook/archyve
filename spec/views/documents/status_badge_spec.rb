require "rails_helper"

RSpec.describe Views::Documents::StatusBadge do
  subject(:html) { described_class.new(status:, shortfall:).call }

  let(:shortfall) { false }

  context "with a processed document" do
    let(:status) { "processed" }

    it { expect(html).to include("text-ok-fg") }

    context "that came through with a shortfall" do
      let(:shortfall) { true }

      it { expect(html).to include("text-warn-fg") }
      it { expect(html).to include(">processed<") }
    end
  end

  context "with a failed document carrying an outcome" do
    let(:status) { "failed" }
    let(:shortfall) { true }

    it { expect(html).to include("text-danger-fg") }
  end
end
