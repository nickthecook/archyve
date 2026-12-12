# frozen_string_literal: true

class Views::Settings::Reviews::Index < Views::Base
  include Views::Admin::Formats

  def initialize(page:, turns:, facets:, query:)
    @page = page
    @turns = turns
    @facets = facets
    @query = query
  end

  def view_template
    breadcrumb(["Settings", settings_path], "Review")
    render Views::Admin::Heading.new(
      title: "Review",
      blurb: "What people asked, what came back, and what they thought of it — without saying who asked."
    ) { export_link if @page.any? }

    render Views::Admin::Filters.new(action: settings_review_path, facets: @facets)
    @page.any? ? listing : empty
  end

  private

  def page_title = "Review"

  # Exports what the filters show, every page of it.
  def export_link
    a(href: settings_review_path(format: :csv, params: @query), class: button_class(:quiet)) { "Export CSV" }
  end

  def listing
    div(class: "flex flex-col gap-3") { @turns.each { card(it) } }
    render Views::Pager.new(page: @page, action: settings_review_path, params: @query)
  end

  def card(turn)
    answer = turn.answer
    a(
      href: settings_review_chat_path(answer.conversation, anchor: Views::Conversations::Message.answer_dom_id(answer)),
      class: "flex flex-col gap-2 rounded-lg border border-line bg-ink/40 px-4 py-3 hover:border-line-2 transition-colors"
    ) do
      div(class: "flex items-start gap-3") do
        p(class: "line-clamp-2 min-w-0 flex-1 text-sm font-medium text-fg break-words") { turn.question&.text.to_s.truncate(300) }
        lock_icon if answer.conversation.locked?
      end
      answered(answer)
      feedback(answer.feedback)
      p(class: "font-mono text-[0.7rem] text-faint tabular-nums") do
        plain [ago(answer.created_at), answer.conversation.agent.name, answer.inference_model&.label].compact.join(" · ")
      end
    end
  end

  def lock_icon
    span(class: "shrink-0 pt-0.5 text-faint", title: "Locked") do
      svg(width: "14", height: "14", viewbox: "0 0 24 24", fill: "none", stroke: "currentColor", stroke_width: "1.8",
        stroke_linecap: "round", stroke_linejoin: "round", role: "img", aria_label: "Locked") do |s|
        s.rect(x: "3", y: "11", width: "18", height: "11", rx: "2")
        s.path(d: "M7 11V7a5 5 0 0 1 10 0v4")
      end
    end
  end

  def answered(answer)
    if answer.failed?
      p(class: "text-sm text-danger-fg break-words") { answer.error }
    else
      p(class: "line-clamp-3 text-sm text-muted break-words") { answer.prose.squish.truncate(500) }
    end
  end

  def feedback(feedback)
    return if feedback.nil?

    div(class: "flex items-start gap-2 text-sm") do
      span(class: "grid h-5 w-5 shrink-0 place-items-center text-accent", title: rating_label(feedback)) do
        render Views::Conversations::RatingIcon.new(feedback.rating) if feedback.rating
      end
      p(class: "line-clamp-2 italic text-muted break-words") { feedback.comment } if feedback.comment
    end
  end

  def rating_label(feedback) = feedback.rating && Views::Conversations::RatingIcon::LABELS[feedback.rating.to_sym]

  def empty
    render Views::Admin::Empty.new(
      message: @query.values.any?(&:present?) ? "No answers match." : "No answers yet.",
      hint: "Feedback appears here as people rate answers or comment on them."
    )
  end
end
