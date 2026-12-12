# frozen_string_literal: true

class Views::Settings::Agents::Index < Views::Base
  FLOORS = {
    visitor: "Everyone",
    curator: "Curators and admins",
    admin: "Admins only"
  }.freeze

  ACCESS = { "everyone" => nil, "granted" => "granted", "creator_only" => "private", "nobody" => "switched off" }.freeze

  def initialize(agents:, toolsets:, default_agent:)
    @agents = agents
    @toolsets = toolsets
    @default_agent = default_agent
  end

  def view_template
    breadcrumb(["Settings", settings_path], "Agents")

    header(class: "mb-8 flex flex-wrap items-start justify-between gap-x-4 gap-y-3") do
      div(class: "min-w-0") do
        h1(class: "text-2xl font-semibold tracking-tight") { "Agents" }
        p(class: "mt-1 text-sm text-muted") { "Who people chat with, and what each one can do." }
      end
      a(href: new_settings_agent_path, class: button_class(:outlined, "shrink-0")) { "New agent" }
    end

    default_agent
    agents
    toolsets
  end

  private

  def page_title = "Agents"

  def default_agent
    div(class: "mb-10 flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between sm:gap-4") do
      div(class: "min-w-0") do
        p(class: "text-sm font-medium text-fg") { Setting.label("chat.default_agent") }
        p(class: "mt-0.5 text-xs text-faint") { Setting.description("chat.default_agent") }
      end
      form(action: settings_default_agent_path, method: "post", class: "flex shrink-0 items-center gap-2") do
        input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
        input(type: "hidden", name: "_method", value: "patch")
        select(
          name: "agent", aria_label: "Default chat agent",
          class: "rounded border border-line bg-void/60 px-2.5 py-1.5 text-xs text-muted outline-none " \
                 "focus:border-accent hover:text-fg transition-colors"
        ) do
          option(value: "", selected: true, disabled: true) { "None qualifies" } unless @default_agent
          @agents.each { |agent| default_option(agent) }
        end
        button(type: "submit", class: button_class(:quiet, "py-1")) { "Save" }
      end
    end
  end

  # Ineligible agents are listed but disabled, so one that's missing says why.
  def default_option(agent)
    reason = ineligible_reason(agent)
    option(value: agent.slug, selected: agent == @default_agent, disabled: reason.present?) do
      reason ? "#{agent.name} (#{reason})" : agent.name
    end
  end

  def ineligible_reason(agent)
    return if agent.default_eligible?
    return "only people granted access" if agent.granted?
    return "private" if agent.creator_only?
    return "switched off" if agent.nobody?

    FLOORS.fetch(agent.role_floor).downcase
  end

  def agents
    div(class: "flex flex-col gap-3") do
      @agents.each do |agent|
        render Views::MenuCard.new(
          href: settings_agent_path(agent),
          title: agent.name,
          description: agent.toolsets.map(&:label).to_sentence.presence || "No toolsets",
          meta: meta(agent),
          tile: false
        ) { render Views::AgentAvatar.new(agent:) }
      end
    end
  end

  def meta(agent)
    [("default" if agent == @default_agent), ("built in" if agent.built_in?), ACCESS.fetch(agent.access_mode)]
      .compact.join(" · ").presence
  end

  # Hairlines, not cards: a toolset has no page of its own to lead to.
  def toolsets
    section(class: "mt-10") do
      h2(class: "text-xs font-medium uppercase tracking-wider text-faint") { "Toolsets" }
      div(class: "mt-1 divide-y divide-line") do
        @toolsets.each do |toolset|
          div(class: "flex items-start justify-between gap-4 py-4") do
            div(class: "min-w-0") do
              p(class: "text-sm font-medium text-fg") { toolset.label }
              p(class: "mt-0.5 text-xs text-faint") { toolset.description }
            end
            span(class: "shrink-0 pt-0.5 text-xs text-muted") { FLOORS.fetch(toolset.role_floor) }
          end
        end
      end
    end
  end
end
