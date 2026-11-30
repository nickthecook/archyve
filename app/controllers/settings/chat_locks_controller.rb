module Settings
  class ChatLocksController < ApplicationController
    require_role :admin

    before_action :set_conversation

    def create
      @conversation.lock!(by: Current.user, reason: params[:reason])
      redirect_to settings_review_chat_path(@conversation), notice: "Chat locked. Nothing more can be asked in it."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to settings_review_chat_path(@conversation), alert: e.record.errors.full_messages.to_sentence
    end

    def destroy
      @conversation.unlock!
      redirect_to settings_review_chat_path(@conversation), notice: "Chat unlocked."
    end

    private

    def set_conversation
      @conversation = Conversation.find(params[:id])
    end
  end
end
