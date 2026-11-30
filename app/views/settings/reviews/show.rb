# frozen_string_literal: true

# Someone else's chat, read-only. Nothing on this page may name or link to the
# person who had it.
class Views::Settings::Reviews::Show < Views::Base
  include Views::Admin::Formats

  def initialize(conversation:, messages:)
    @conversation = conversation
    @messages = messages
  end

  def view_template
    breadcrumb(["Settings", settings_path], ["Review", settings_review_path], title)
    @conversation.locked? ? unlock_panel : lock_panel
    render Views::Conversations::Transcript.new(conversation: @conversation, messages: @messages, editable: false)
  end

  private

  def lock_panel
    lock_form(class: "mb-8 flex flex-wrap items-center gap-3") do
      input(
        type: "text", name: "reason", maxlength: 500, autocomplete: "off",
        placeholder: "Why lock it? Optional, and shown to the person who asked.",
        class: "min-w-0 flex-1 #{input_classes}"
      )
      button(type: "submit", class: button_class(:quiet, "shrink-0")) { "Lock" }
    end
  end

  def unlock_panel
    lock_form(class: "mb-8 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-line px-4 py-3 text-sm") do
      input(type: "hidden", name: "_method", value: "delete")
      div(class: "min-w-0") do
        p(class: "text-fg") { "Locked #{ago(@conversation.locked_at)} by #{@conversation.locked_by&.email_address || 'a former admin'}." }
        p(class: "mt-1 italic text-muted break-words") { @conversation.lock_reason } if @conversation.lock_reason
      end
      button(type: "submit", class: button_class(:quiet, "shrink-0")) { "Unlock" }
    end
  end

  def lock_form(**, &)
    form(action: settings_review_chat_lock_path(@conversation), method: "post", **) do
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      yield
    end
  end

  def input_classes
    "rounded border border-line bg-void/60 px-3 py-2 text-sm text-fg placeholder:text-faint " \
      "outline-none focus:border-accent transition-colors"
  end

  def title = @conversation.title.presence || "Untitled chat"
  def page_title = title
end
