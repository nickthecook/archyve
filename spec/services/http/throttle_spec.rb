require "rails_helper"

RSpec.describe Http::Throttle do
  let(:endpoint) { create(:bookstack_endpoint) }
  let(:stubs) { Faraday::Adapter::Test::Stubs.new }
  let(:connection) do
    Faraday.new(url: "https://wiki.test") do |f|
      f.use described_class, endpoint: endpoint
      f.adapter(:test, stubs)
    end
  end
  let(:status) { 429 }
  let(:headers) { { "Retry-After" => "30" } }
  let(:result) { connection.get("/api/pages") }

  before { stubs.get("/api/pages") { [status, headers, ""] } }

  around { |example| freeze_time { example.run } }

  context "when the server answers normally" do
    let(:status) { 200 }

    it { expect(result.status).to eq(200) }

    it "leaves the endpoint unpaused" do
      result
      expect(endpoint.throttle_remaining).to be_nil
    end
  end

  context "when the server answers 429 with Retry-After in seconds" do
    it "raises with the server's wait" do
      expect { result }.to raise_error(Http::Throttled) { |error| expect(error.retry_after).to eq(30) }
    end

    it "pauses the endpoint for that long" do
      expect { result }.to raise_error(Http::Throttled)
      expect(endpoint.throttle_remaining).to eq(30)
    end
  end

  context "when Retry-After is an HTTP-date" do
    let(:headers) { { "Retry-After" => 90.seconds.from_now.httpdate } }

    it "waits until then" do
      expect { result }.to raise_error(Http::Throttled) { |error| expect(error.retry_after).to eq(90) }
    end
  end

  context "when the 429 carries no Retry-After" do
    let(:headers) { {} }

    it "falls back to the default wait" do
      expect { result }.to raise_error(Http::Throttled) { |error| expect(error.retry_after).to eq(described_class::DEFAULT_WAIT) }
    end
  end

  context "when Retry-After is absurdly long" do
    let(:headers) { { "Retry-After" => "999999" } }

    it "caps the wait" do
      expect { result }.to raise_error(Http::Throttled) { |error| expect(error.retry_after).to eq(described_class::MAX_WAIT) }
    end
  end

  context "when the server answers 503 with Retry-After" do
    let(:status) { 503 }

    it { expect { result }.to raise_error(Http::Throttled) }
  end

  context "when the server answers 503 without Retry-After" do
    let(:status) { 503 }
    let(:headers) { {} }

    it "leaves it to the caller as an ordinary failure" do
      expect(result.status).to eq(503)
    end
  end

  context "when another worker has already paused the endpoint" do
    before { Endpoint.find(endpoint.id).throttle_for!(20) }

    it "raises with what is left of the pause" do
      expect { result }.to raise_error(Http::Throttled) { |error| expect(error.retry_after).to eq(20) }
    end

    it "does not call the server" do
      expect { result }.to raise_error(Http::Throttled)
      expect { stubs.verify_stubbed_calls }.to raise_error(RuntimeError, /Expected.*api\/pages/)
    end
  end
end
