require "rails_helper"

RSpec.describe Ingestion::AwaitJob do
  subject(:job) { described_class.new }

  let(:result) { job.perform(document, generation, started_at) }
  let(:generation) { 0 }
  let(:started_at) { nil }
  let(:status) { "started" }
  let(:docling_result) { Docling::Result.new({ "status" => "success", "document" => { "json_content" => {} } }) }
  let(:client) do
    instance_double(Docling::Client, poll: Docling::Task.new(id: "task-1", status:, position: nil), result: docling_result)
  end
  let(:attempts) { 0 }
  let(:document) do
    create(:document, :with_file, status: "converting", claimed_from_status: "processed", claimed_at: 1.minute.ago,
      docling_task_id: "task-1", conversion_attempts: attempts, source_version: "v1", wanted_version: "v2",
      source_metadata: { "checksum" => "old", "fetched_version" => "v2", "fetched_checksum" => "new" })
  end

  before { allow(Docling::Client).to receive(:new).and_return(client) }

  describe "#perform" do
    context "while the task is running" do
      it "polls again, remembering when it started" do
        freeze_time do
          expect { result }.to have_enqueued_job(described_class).with(document, 0, Time.current)
        end
      end

      it "waits before polling again" do
        freeze_time do
          expect { result }.to have_enqueued_job(described_class).at(described_class.poll_interval.from_now)
        end
      end
    end

    context "while the task is queued in Docling" do
      let(:status) { "pending" }

      it "doesn't start the clock" do
        expect { result }.to have_enqueued_job(described_class).with(document, 0, nil)
      end

      context "for longer than the queue timeout" do
        before { document.update!(claimed_at: (described_class.queue_timeout + 1).seconds.ago) }

        it "fails the document as stalled" do
          result
          expect(document.reload).to have_attributes(status: "failed", outcome_kind: "conversion_stalled")
        end
      end
    end

    context "when the task has run past the timeout" do
      let(:started_at) { (described_class.conversion_timeout + 1).seconds.ago }

      it "fails the document as stalled" do
        result
        expect(document.reload).to have_attributes(status: "failed", outcome_kind: "conversion_stalled", docling_task_id: nil)
      end

      it "settles the version so the next scan doesn't retry it" do
        result
        expect(document.reload).to have_attributes(source_version: "v2", wanted_version: nil)
      end

      it "frees the slot" do
        expect { result }.to have_enqueued_job(Ingestion::DispatchJob)
      end
    end

    context "when the task has succeeded" do
      let(:status) { "success" }

      it "moves the document on to indexing" do
        result
        expect(document.reload).to have_attributes(status: "indexing", docling_task_id: nil, claimed_at: nil)
      end

      it "keeps Docling's result" do
        result
        expect(JSON.parse(document.reload.extraction.download)).to eq(docling_result.raw)
      end

      it "settles the version it converted" do
        result
        expect(document.reload).to have_attributes(source_version: "v2", wanted_version: nil)
      end

      it "promotes the converted checksum" do
        result
        expect(document.reload.source_metadata["checksum"]).to eq("new")
      end

      it "indexes it" do
        expect { result }.to have_enqueued_job(Ingestion::IndexJob).with(document)
      end

      it "frees the slot" do
        expect { result }.to have_enqueued_job(Ingestion::DispatchJob)
      end

      context "and the scan has wanted a newer version since" do
        before { document.update!(wanted_version: "v3") }

        it "keeps wanting it" do
          result
          expect(document.reload).to have_attributes(source_version: "v2", wanted_version: "v3")
        end
      end
    end

    context "when the conversion failed" do
      let(:status) { "failure" }

      before { allow(client).to receive(:result).and_raise(Docling::Client::ConversionFailed, "bad page") }

      it "fails the document" do
        result
        expect(document.reload).to have_attributes(status: "failed", outcome_kind: "conversion_rejected")
      end
    end

    context "when Docling has lost the task" do
      before { allow(client).to receive(:poll).and_raise(Docling::Client::TaskLost, "gone") }

      it "puts the document back to be dispatched again" do
        result
        expect(document.reload).to have_attributes(status: "processed", conversion_attempts: 1, docling_task_id: nil)
      end

      context "for the last time it's allowed to" do
        let(:attempts) { described_class::MAX_ATTEMPTS - 1 }

        it "fails the document as stalled" do
          result
          expect(document.reload).to have_attributes(status: "failed", outcome_kind: "conversion_stalled")
        end
      end
    end

    context "when Docling is unreachable" do
      before { allow(client).to receive(:poll).and_raise(Docling::Client::Unreachable, "refused") }

      it "tries again later" do
        expect { result }.to have_enqueued_job(described_class).with(document, 0, nil)
      end

      it "leaves the document converting" do
        result
        expect(document.reload.status).to eq("converting")
      end
    end

    context "from a chain SweepJob has replaced" do
      before { document.update!(await_generation: 1) }

      it "stops without polling" do
        result
        expect(client).not_to have_received(:poll)
      end
    end
  end
end
