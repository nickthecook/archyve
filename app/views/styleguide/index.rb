# frozen_string_literal: true

# The living style guide: every entry below renders the *real* component or the
# exact class string the app uses, so this page cannot quietly drift from the
# UI the way docs/design.md can. If something here looks wrong, the app is
# wrong. Admin-only — it is a maker's tool, not a feature.
#
# Entries are labelled "component" (a class other views render, so it is
# guaranteed truthful) or "pattern" (a class string duplicated here, which can
# drift — promote it to a component if it starts mattering).
class Views::Styleguide::Index < Views::Base
  # Literal class strings, deliberately: Tailwind scans these .rb files as text,
  # so a computed "bg-#{token}" would never be generated.
  PALETTE = [
    ["void", "bg-void", "Ground"],
    ["base", "bg-base", "Page"],
    ["ink", "bg-ink", "Raised surface"],
    ["line", "bg-line", "Structure, at rest"],
    ["line-2", "bg-line-2", "Structure, on hover"],
    ["fg", "bg-fg", "Primary text"],
    ["muted", "bg-muted", "Body / secondary text"],
    ["faint", "bg-faint", "Supporting detail"],
    ["accent", "bg-accent", "Interaction & consequence"],
    ["accent-dim", "bg-accent-dim", "Accent, pressed"],
    ["on-accent", "bg-on-accent", "On solid brass"],
    ["danger", "bg-danger", "Failed, destructive"],
    ["warn", "bg-warn", "Stalled, caution"],
    ["ok", "bg-ok", "Healthy, done"]
  ].freeze

  # Labelled by weight, and rendered from Components::Base::BUTTON — so this
  # section shows what the app renders rather than a copy that can drift.
  BUTTONS = [
    [:solid, "Commits something — form submits only"],
    [:outlined, "Primary, but only opens something"],
    [:quiet, "Secondary actions"],
    [:danger, "Destroys something — always confirmed"]
  ].freeze

  SAMPLE = Struct.new(:recorded, :service, :took, :body)

  SCREEN = Data.define(:older, :newer) do
    def older? = older
    def newer? = newer
    def older_cursor = "older"
    def newer_cursor = "newer"
  end

  def view_template
    heading
    section("Palette", "component") { palette }
    section("Doorways", "component") { doorways }
    section("Breadcrumbs", "component") { breadcrumbs }
    section("Buttons", "pattern") { buttons }
    section("Switches", "component") { switches }
    section("Status", "component") { statuses }
    section("Scope", "component") { scopes }
    section("Cards", "pattern") { cards }
    section("Menu rows", "component") { menu_rows }
    section("Agent avatars", "component") { agent_avatars }
    section("Paging", "component") { paging }
    section("Admin pages", "component") { admin_pages }
    section("Derived & empty", "pattern") { derived }
    section("Unfinished setup", "component") { unfinished_setup }
    section("Numerals", "pattern") { numerals }
    section("Working", "component") { spinners }
  end

  private

  def page_title = "Style guide"

  def heading
    header(class: "mb-7") do
      h1(class: "text-2xl font-semibold tracking-tight") { "Style guide" }
      p(class: "mt-1 text-sm text-muted") do
        plain "Rendered from the real components. The rules behind these choices live in "
        code(class: "font-mono text-xs text-faint") { "docs/design.md" }
        plain "; the colour values live in the Tailwind "
        code(class: "font-mono text-xs text-faint") { "@theme" }
        plain " block."
      end
    end
  end

  def section(title, kind)
    div(class: "mb-10") do
      div(class: "mb-3 flex items-baseline gap-2") do
        h2(class: "text-xs font-semibold uppercase tracking-[0.18em] text-muted") { title }
        span(class: "font-mono text-[0.65rem] text-faint") { kind }
      end
      yield
    end
  end

  def palette
    div(class: "grid grid-cols-2 gap-2 sm:grid-cols-3") do
      PALETTE.each do |name, swatch, role|
        div(class: "flex items-center gap-3 rounded-lg border border-line bg-ink/40 p-3") do
          span(class: "h-8 w-8 shrink-0 rounded border border-line-2 #{swatch}")
          div(class: "min-w-0") do
            p(class: "font-mono text-xs text-fg") { name }
            p(class: "truncate text-[0.7rem] text-faint") { role }
          end
        end
      end
    end
  end

  # The real component, so the rail, tile and chevron can never drift from the
  # ones on the collections page.
  def doorways
    div(class: "flex flex-col gap-3") do
      render Views::Doorway.new(
        href: styleguide_path, title: "With everything",
        description: "Description, count, chevron — the full row.", meta: "2 sources"
      ) { sample_icon }
      render Views::Doorway.new(href: styleguide_path, title: "Title only") { sample_icon }
    end
  end

  # The counterpart to a doorway: a doorway leads across, a trail leads back up.
  # The last crumb is the page itself and doesn't link.
  def breadcrumbs
    div(class: "flex flex-col gap-1") do
      breadcrumb(["Collections", styleguide_path], "Archyve Design")
      breadcrumb(["Settings", styleguide_path], ["Inference", styleguide_path], ["tensor", styleguide_path], "Edit")
    end
  end

  def buttons
    div(class: "flex flex-wrap items-center gap-3") do
      BUTTONS.each do |weight, role|
        div(class: "flex flex-col gap-1.5") do
          button(type: "button", class: button_class(weight)) { weight.to_s.capitalize }
          span(class: "text-[0.7rem] text-faint") { role }
        end
      end
    end
  end

  # The real control, rendered outside its form and as type="button" so both
  # states can sit here without a poke flipping a setting. A switch acts on its
  # own — it is the one control with no Save behind it.
  def switches
    div(class: "rounded-lg border border-line bg-ink/40 p-4") do
      div(class: "flex flex-wrap items-center gap-x-8 gap-y-3") do
        [false, true].each do |on|
          div(class: "flex items-center gap-2.5") do
            render Views::Settings::Switch.new(on: on, label: "Example setting", type: "button")
            span(class: "font-mono text-[0.65rem] text-faint") { on ? "on" : "off" }
          end
        end
      end
      p(class: "mt-4 text-xs text-faint") do
        "Brass only while on: it reports a state that costs something. Off is structure, not colour."
      end
    end
  end

  def statuses
    div(class: "flex flex-wrap items-center gap-2") do
      Views::Documents::StatusBadge::COLORS.each_key do |status|
        render Views::Documents::StatusBadge.new(status:)
      end
      render Views::Documents::StatusBadge.new(status: "processed", shortfall: true)
    end
  end

  def scopes
    div(class: "flex flex-wrap items-center gap-2") do
      render Views::ScopeChip.new(label: "All collections")
      render Views::ScopeChip.new(label: "In Handbook")
      render Views::ScopeChip.new(label: "no collections", searching: false)
    end
  end

  def cards
    div(class: "grid grid-cols-1 gap-3 sm:grid-cols-2") do
      2.times do |i|
        div(class: "rounded-lg border border-line bg-ink/40 p-4 hover:border-line-2 transition-colors") do
          p(class: "text-sm font-medium text-fg") { "Card #{i + 1}" }
          p(class: "mt-1 text-xs text-faint") { "One costume for every repeated item on a page." }
        end
      end
    end
  end

  # The card a menu page repeats: no rail, because every row leads elsewhere.
  # The counterpart to a doorway, which is the one row that does get one.
  def menu_rows
    div(class: "flex flex-col gap-3") do
      render Views::MenuCard.new(
        href: styleguide_path, title: "With everything",
        description: "Icon, description and a count — the full row.", meta: "4 models"
      ) { sample_icon }
      render Views::MenuCard.new(href: styleguide_path, title: "Title only") { sample_icon }
    end
  end

  # One agent per tint, so a new tint is checked against both grounds here first.
  def agent_avatars
    div(class: "flex flex-wrap items-center gap-3") do
      Views::AgentAvatar::TINTS.zip(["Archivist", "Policy Bot", "Admin Support", "Field Notes", "Legal", "HR Helper"]) do |tint, name|
        slug = (1..).lazy.map { "sample-#{it}" }.find { Views::AgentAvatar.tint_for(it) == tint }
        render Views::AgentAvatar.new(agent: Agent.new(name:, slug:))
      end
      render Views::AgentAvatar.new(agent: Agent.new(name: "Archivist", slug: "sample-1"), size: :lg)
    end
  end

  def derived
    div(class: "rounded-lg border border-dashed border-line px-4 py-8 text-center") do
      p(class: "text-sm text-muted") { "Dashed means \"not a real thing\"" }
      p(class: "mt-1 text-xs text-faint") { "Derived views, empty states, and no-match placeholders." }
    end
  end

  def unfinished_setup
    render Views::UnfinishedSetup.new(
      title: "Choose a library to finish setting up",
      hint: "Sources can't use this endpoint until it has one."
    ) do
      select(class: "w-full rounded border border-line bg-void/60 px-3 py-2 text-sm text-fg outline-none focus:border-accent") do
        option { "Choose a library…" }
        option { "Documents" }
      end
    end
  end

  def numerals
    div(class: "rounded-lg border border-line bg-ink/40 p-4") do
      [1234, 88, 7].each do |n|
        div(class: "flex items-center justify-between border-b border-line/60 py-1 last:border-0") do
          span(class: "text-sm text-muted") { "Row" }
          span(class: "font-mono tabular-nums text-sm text-fg") { n.to_s }
        end
      end
    end
  end

  # Three sizes at once, because the beat reads differently small: at 12px the
  # flip is most of what you see, at 24px the travel is.
  def spinners
    div(class: "rounded-lg border border-line bg-ink/40 p-4") do
      div(class: "flex flex-wrap items-center gap-x-6 gap-y-3") do
        [12, 15, 24].each do |size|
          div(class: "flex items-center gap-2.5") do
            span(class: "grid h-7 w-7 place-items-center rounded bg-accent/10 text-accent") do
              render Views::Spinner.new(size:)
            end
            span(class: "font-mono text-[0.65rem] text-faint tabular-nums") { "#{size}px" }
          end
        end
        span(class: "ml-2 flex items-center gap-2 text-faint") do
          render Views::Spinner.new(size: 15)
          span(class: "text-xs") { "inherits colour" }
        end
      end
      p(class: "mt-4 text-xs text-faint") do
        plain "#{Views::Spinner::DEGREES}° a beat, #{Views::Spinner::BEAT_MS}ms a beat. "
        plain "Reduced motion holds it still and breathes instead."
      end
    end
  end

  # Both ends available, which a real page only has in the middle of a list.
  def paging
    render Views::Pager.new(page: SCREEN.new(older: true, newer: true), action: styleguide_path)
  end

  # The kit generated admin pages are built from — a table of records, one
  # record as a field list, and what either shows with nothing in it. Rendered
  # from stand-in rows, since this page has no records of its own.
  def admin_pages
    div(class: "flex flex-col gap-4") do
      render Views::Admin::Filters.new(action: styleguide_path, facets: sample_facets)
      render Views::Admin::Table.new(rows: samples, fields: record_fields, href: ->(_row) { styleguide_path })
      render Views::Admin::FieldList.new(record: samples.first, fields: record_fields + [body_field])
      render Views::Admin::Empty.new(
        message: "Nothing recorded yet.",
        hint: "Dashed and quiet, like every other empty state."
      )
    end
  end

  def sample_facets
    [
      Views::Admin::Facet.new(label: "Kind", param: "kind", options: ["chat", "discovery"], selected: "chat"),
      Views::Admin::Facet.new(label: "Host", param: "host", options: ["tensor"])
    ]
  end

  def record_fields
    [
      Views::Admin::Field.new("When", mono: true) { |row| row.recorded },
      Views::Admin::Field.new("Service") { |row| row.service },
      Views::Admin::Field.new("Took", numeric: true) { |row| row.took }
    ]
  end

  def body_field
    Views::Admin::Field.new("Body") { |row| render Views::Admin::Json.new(value: row.body) }
  end

  def samples
    [
      SAMPLE.new("2 minutes ago", "ollama", "1,234 ms", { "model" => "llama3.2", "stream" => true }),
      SAMPLE.new("3 hours ago", "docling", "812 ms", nil)
    ]
  end

  def sample_icon
    svg(width: "18", height: "18", viewbox: "0 0 24 24", fill: "none", stroke: "currentColor", stroke_width: "1.6", aria_hidden: "true") do |s|
      s.path(d: "M3 8a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Z")
    end
  end
end
