# frozen_string_literal: true

# A choice still to make before something works, with the control for it as
# the content block. See "Unfinished setup wears warn" in docs/design.md.
class Views::UnfinishedSetup < Components::Base
  def initialize(title:, hint:)
    @title = title
    @hint = hint
  end

  def view_template(&)
    div(class: "rounded border border-warn/40 bg-warn/5 p-3") do
      p(class: "flex items-center gap-2 text-sm font-medium text-warn-fg") do
        warning_icon
        plain @title
      end
      p(class: "mt-0.5 mb-2 text-xs text-faint") { @hint }
      yield
    end
  end

  private

  def warning_icon
    svg(class: "shrink-0", width: "16", height: "16", viewbox: "0 0 24 24", fill: "none", stroke: "currentColor",
      stroke_width: "2", stroke_linecap: "round", stroke_linejoin: "round", aria_hidden: "true") do |s|
      s.path(d: "m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3")
      s.path(d: "M12 9v4")
      s.path(d: "M12 17h.01")
    end
  end
end
