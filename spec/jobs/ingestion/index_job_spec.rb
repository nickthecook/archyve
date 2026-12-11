require "rails_helper"

RSpec.describe Ingestion::IndexJob do
  subject(:job) { described_class.new }

  let(:result) { job.perform(document) }
  let(:document) do
    create(:document, :with_file, status: "indexing").tap do
      it.extraction.attach(io: StringIO.new("{}"), filename: "docling.json", content_type: "application/json")
    end
  end
  let(:items) { [Docling::Result::Item.new(text: "Body text.", markdown: "Body text.", label: "text", level: nil, page: nil)] }
  let(:partial) { false }
  let(:docling_result) { instance_double(Docling::Result, items:, partial?: partial, errors: ["Page 2 failed to parse."]) }
  let(:vector) { Array.new(768) { 0.1 } }

  let!(:embedding_model) { create(:embedding_model) }

  before do
    allow(Docling::Result).to receive(:new).and_return(docling_result)
    allow(Embeddings::Embed).to receive(:document).and_return(vector)
  end

  describe "#perform" do
    context "with a document Docling converted" do
      it "marks it processed" do
        result
        expect(document.reload.status).to eq("processed")
      end

      it "stores the chunks" do
        expect { result }.to change { document.chunks.count }.from(0).to(1)
      end

      it "embeds each chunk with the corpus model" do
        result
        expect(document.chunks.first.embeddings.first.embedding_model).to eq(embedding_model.name)
      end
    end

    context "with a 1536-dimension embedding model" do
      let!(:embedding_model) { create(:embedding_model, name: "text-embedding-3-small", dimensions: 1536) }
      let(:vector) { Array.new(1536) { 0.1 } }

      it "stores the vector in the 1536 column" do
        result
        expect(document.chunks.first.embeddings.first.embedding_1536.size).to eq(1536)
      end
    end

    context "with chunks from an earlier version" do
      before { create(:chunk, document:, position: 0, content: "stale") }

      it "replaces them" do
        result
        expect(document.chunks.reload.pluck(:content)).to eq(["Body text."])
      end
    end

    context "with a clean conversion of an empty document" do
      let(:items) { [] }

      it "is processed, with the shortfall recorded" do
        result
        expect(document.reload).to have_attributes(
          status: "processed", outcome_stage: "chunk", outcome_kind: "nothing_extracted"
        )
      end

      context "that had chunks from an earlier version" do
        before { create(:chunk, document:, position: 0, content: "stale") }

        it "drops them" do
          expect { result }.to change { document.chunks.count }.from(1).to(0)
        end
      end
    end

    context "with a partial conversion" do
      let(:partial) { true }

      it "is processed, with the shortfall recorded" do
        result
        expect(document.reload).to have_attributes(status: "processed", outcome_kind: "partial_extraction")
      end

      context "and nothing readable survived" do
        let(:items) { [] }

        it "fails at the chunk stage" do
          suppress(Ingestion::NothingReadable) { result }
          expect(document.reload).to have_attributes(status: "failed", outcome_stage: "chunk")
        end
      end
    end

    context "when nothing is configured to embed with" do
      before { allow(Embeddings::Embed).to receive(:document).and_raise(Embeddings::Embed::NotConfigured) }

      it "blames the embed stage" do
        suppress(Embeddings::Embed::NotConfigured) { result }
        expect(document.reload).to have_attributes(outcome_stage: "embed", outcome_kind: "not_configured")
      end
    end

    context "with a document no longer indexing" do
      let(:document) { create(:document, status: "processed") }

      it "leaves it alone" do
        expect { result }.not_to(change { document.reload.updated_at })
      end
    end
  end
end
