# frozen_string_literal: true

class Views::Settings::Agents::Form < Views::Base
  CHOICE = "flex cursor-pointer items-start gap-2.5 text-sm text-muted hover:text-fg transition-colors"
  INPUT = "w-full rounded border border-line bg-void/60 px-3 py-2 text-sm text-fg placeholder:text-faint " \
          "outline-none focus:border-accent transition-colors"

  def initialize(agent:, collections:, toolsets:, models:, checked_collection_ids:)
    @agent = agent
    @models = models
    @collections = collections
    @toolsets = toolsets
    @checked_collection_ids = checked_collection_ids
  end

  def view_template
    breadcrumb(*trail, title)

    header(class: "mb-7") do
      h1(class: "text-2xl font-semibold tracking-tight") { title }
      p(class: "mt-1 text-sm text-muted") { subtitle }
    end

    form(action:, method: "post", enctype: "multipart/form-data", class: "flex flex-col gap-7") do
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      input(type: "hidden", name: "_method", value: "patch") if @agent.persisted?
      errors if @agent.errors.any?

      @agent.built_in? ? built_in_fields : fields
      actions
    end
  end

  private

  def page_title = title

  def subtitle
    return "Built into Archyve, so only who can chat with it can be changed." if @agent.built_in?

    "Who it is, what it can do, and who can chat with it."
  end

  def fields
    name_field
    avatar_field
    prompt_field
    model_field
    toolsets_field
    access_field
    collections_field
  end

  def built_in_fields
    avatar_field
    access_field unless @agent.access_locked?
  end

  def title = @agent.persisted? ? "Edit #{@agent.name_was}" : "New agent"

  def trail
    crumbs = [["Settings", settings_path], ["Agents", settings_agents_path]]
    crumbs << [@agent.name_was, settings_agent_path(@agent)] if @agent.persisted?
    crumbs
  end

  def action = @agent.persisted? ? settings_agent_path(@agent) : settings_agents_path

  def name_field
    field("Name") do
      input(type: "text", name: "agent[name]", value: @agent.name, required: true, autofocus: @agent.new_record?, class: INPUT)
    end
  end

  def avatar_field
    avatar = @agent.saved_avatar
    field("Picture", "#{Views::Settings::Brandings::Show::IMAGE_LIMITS} Without one, it shows its initials.") do
      div(class: "flex items-center gap-4", data: { controller: "image-preview" }) do
        div(hidden: avatar.present?, data: { image_preview_target: "fallback" }) do
          render Views::AgentAvatar.new(agent: @agent, size: :lg, generated: true)
        end
        div(hidden: avatar.nil?, data: { image_preview_target: "frame" }) do
          img(
            src: (rails_representation_path(avatar.variant(:square), only_path: true) if avatar), alt: "",
            class: "#{Views::AgentAvatar::SHAPE} #{Views::AgentAvatar::SIZES.fetch(:lg)} object-cover",
            data: { image_preview_target: "image" }
          )
        end
        div(class: "flex min-w-0 flex-col gap-2") do
          input(
            type: "file", name: "agent[avatar]", accept: Setting::IMAGE_TYPES.join(","),
            class: Views::Documents::UploadFields::FILE_INPUT,
            data: { image_preview_target: "input", action: "image-preview#show" }
          )
          remove_avatar if avatar
        end
      end
    end
  end

  def remove_avatar
    label(class: "flex cursor-pointer items-center gap-2 text-sm text-muted") do
      input(type: "checkbox", name: "agent[remove_avatar]", value: "1", class: "accent-accent", data: { image_preview_target: "remove" })
      span { "Remove picture" }
    end
  end

  def prompt_field
    field("Prompt", "Its voice, identity and purpose. Each toolset adds the rules its tools depend on.") do
      textarea(
        name: "agent[prompt]", rows: "5",
        data: { controller: "autogrow", action: "input->autogrow#resize" },
        class: "#{INPUT} resize-none overflow-y-hidden"
      ) { @agent.prompt }
    end
  end

  def model_field
    field("Model", "What its chats are answered with.") do
      select(name: "agent[inference_model_id]", class: INPUT) do
        option(value: "", selected: @agent.inference_model_id.nil?) { "Instance default (#{InferenceModel.default_chat&.label || "none set"})" }
        @models.each { |model| option(value: model.id, selected: model.id == @agent.inference_model_id) { model.label } }
      end
      input(type: "hidden", name: "agent[model_overridable]", value: "0")
      div(class: "mt-3") do
        choice("checkbox", "agent[model_overridable]", "1", @agent.model_overridable?,
          "Let people choose a different model", "Shows the model picker in chats with this agent.")
      end
    end
  end

  def toolsets_field
    field("Toolsets", "Who can chat is limited to people the most restricted toolset allows.") do
      input(type: "hidden", name: "agent[toolset_keys][]", value: "")
      div(class: "flex flex-col gap-2.5") do
        @toolsets.each do |toolset|
          choice("checkbox", "agent[toolset_keys][]", toolset.key, @agent.toolset_keys.include?(toolset.key),
            toolset.label, "#{toolset.description} #{Views::Settings::Agents::Index::FLOORS.fetch(toolset.role_floor)}.")
        end
      end
    end
  end

  def access_field
    field("Access mode") do
      div(class: "flex flex-col gap-2.5") do
        access_choice("everyone", "Everyone", "Anyone the toolsets allow.")
        access_choice("granted", "People granted access", "Chosen on its People page once it's saved.")
        access_choice("creator_only", "Only #{creator_name}", "Nobody else can chat with it, admins included.") unless @agent.built_in?
        access_choice("nobody", "No one", "Switched off. Nobody can chat with it, admins included.")
      end
    end
  end

  def creator_name = @agent.creator&.email_address || "you"

  def access_choice(value, label_text, hint)
    choice("radio", "agent[access_mode]", value, @agent.access_mode == value, label_text, hint)
  end

  def collections_field
    field("Draws on", "Only matters with the Archive toolset.") do
      div(class: "flex flex-col gap-2.5") do
        choice("radio", "agent[collection_mode]", "user", @agent.user_collections?,
          "What the person chatting can read", "They can narrow it when they start a chat.")
        choice("radio", "agent[collection_mode]", "fixed", @agent.fixed_collections?,
          "These collections", "Shared with everyone who can chat with it, so you need to manage each one you add.")
        collection_list
      end
    end
  end

  def collection_list
    input(type: "hidden", name: "agent[collection_ids][]", value: "")
    return p(class: "ml-6 text-xs text-faint") { "There are no collections yet." } if @collections.empty?

    div(class: "ml-6 flex flex-wrap gap-2") do
      @collections.each do |collection|
        label(class: "inline-flex cursor-pointer items-center gap-1.5 rounded-full border border-line px-2.5 py-1 text-xs text-muted hover:border-line-2 hover:text-fg transition-colors") do
          input(type: "checkbox", name: "agent[collection_ids][]", value: collection.id,
            checked: @checked_collection_ids.include?(collection.id), class: "accent-accent")
          plain collection.name
        end
      end
    end
  end

  def choice(type, name, value, checked, label_text, hint)
    label(class: CHOICE) do
      input(type:, name:, value:, checked:, class: "mt-1 h-3.5 w-3.5 accent-accent")
      span do
        span(class: "block text-fg") { label_text }
        span(class: "block text-xs text-faint") { hint }
      end
    end
  end

  def field(label_text, hint = nil)
    div do
      p(class: "text-sm font-medium text-fg") { label_text }
      p(class: "mt-0.5 mb-2 text-xs text-faint") { hint } if hint
      div(class: hint ? nil : "mt-2") { yield }
    end
  end

  def errors
    div(class: "rounded border border-danger/40 bg-danger/5 px-4 py-3") do
      p(class: "text-sm font-medium text-danger-fg") { "This agent couldn't be saved." }
      ul(class: "mt-1.5 list-disc pl-4 text-sm text-danger-fg/80") do
        @agent.errors.full_messages.each { |message| li { message } }
      end
    end
  end

  def actions
    div(class: "flex items-center gap-3") do
      button(type: "submit", class: button_class(:solid)) { @agent.persisted? ? "Save" : "Create agent" }
      a(href: @agent.persisted? ? settings_agent_path(@agent) : settings_agents_path,
        class: "text-sm text-muted hover:text-fg transition-colors") { "Cancel" }
    end
  end
end
