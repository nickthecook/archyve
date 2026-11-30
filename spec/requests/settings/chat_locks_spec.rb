require "rails_helper"

RSpec.describe "Settings::ChatLocks", :unauthenticated, type: :request do
  let(:admin) { create(:user, :admin) }
  let(:conversation) { create(:conversation, user: create(:user)) }

  before { sign_in(admin) }

  describe "POST /settings/review/chats/:id/lock" do
    subject(:request) { post settings_review_chat_lock_path(conversation), params: }

    let(:params) { { reason: "Went off the rails." } }

    it "locks the chat" do
      request
      expect(conversation.reload).to be_locked
    end

    it "records who locked it and why" do
      request
      expect(conversation.reload).to have_attributes(locked_by: admin, lock_reason: "Went off the rails.")
    end

    it "refreshes the owner's open page" do
      expect { request }.to have_broadcasted_to(conversation.to_gid_param)
    end

    it "goes back to the chat under Review" do
      request
      expect(response).to redirect_to(settings_review_chat_path(conversation))
    end

    context "without a reason" do
      let(:params) { { reason: "  " } }

      it "still locks the chat" do
        request
        expect(conversation.reload).to have_attributes(locked?: true, lock_reason: nil)
      end
    end

    context "with a reason that is too long" do
      let(:params) { { reason: "x" * 501 } }

      it "leaves the chat open" do
        request
        expect(conversation.reload).not_to be_locked
      end

      it "says why" do
        request
        expect(flash[:alert]).to include("too long")
      end
    end

    context "when signed in below admin" do
      before { sign_in(create(:user, :curator)) }

      it "refuses" do
        request
        expect(response).to redirect_to(root_path)
      end

      it "leaves the chat open" do
        request
        expect(conversation.reload).not_to be_locked
      end
    end
  end

  describe "DELETE /settings/review/chats/:id/lock" do
    subject(:request) { delete settings_review_chat_lock_path(conversation) }

    let(:conversation) do
      create(:conversation, user: create(:user), locked_at: 1.day.ago, locked_by: admin, lock_reason: "Went off the rails.")
    end

    it "unlocks the chat" do
      request
      expect(conversation.reload).to have_attributes(locked?: false, locked_by: nil, lock_reason: nil)
    end

    it "refreshes the owner's open page" do
      expect { request }.to have_broadcasted_to(conversation.to_gid_param)
    end
  end
end
