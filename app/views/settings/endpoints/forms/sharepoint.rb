# frozen_string_literal: true

class Views::Settings::Endpoints::Forms::Sharepoint < Views::Settings::Endpoints::Form
  private

  def address_hint = "The site's address, ending at its name — nothing after /sites/<name>."
  def address_placeholder = "https://example.sharepoint.com/sites/Team"

  def new_submit_label = "Next"

  def library_field
    return unchosen_library_field if @endpoint.drive_id.blank?

    field("Library", library_hint) { library_choice }
  end

  def library_hint = "Which of the site's document libraries this endpoint reads. Sources on it can only pick folders inside it."

  def unchosen_library_field
    render Views::UnfinishedSetup.new(
      title: "Choose a library to finish setting up",
      hint: "Sources can't use this endpoint until it has one. #{library_hint}"
    ) { library_choice }
  end

  def library_choice
    return library_note("Fixed while sources read from it.", library_name) if @endpoint.drive_id.present? && @endpoint.sources.exists?
    return library_error if @catalogue&.error
    return library_note("This site has no document libraries this app can see.") if drives.empty?

    select(name: "endpoint[drive_id]", autofocus: @endpoint.drive_id.blank?, class: input_classes) do
      option(value: "", selected: true) { "Choose a library…" } if @endpoint.drive_id.blank?
      drives.each do |drive|
        option(value: drive.id, selected: drive.id == @endpoint.drive_id) { drive.name }
      end
    end
  end

  def library_note(hint, value = nil)
    div(class: "rounded border border-line bg-void/40 px-3 py-2.5") do
      p(class: "text-sm text-fg") { value } if value
      p(class: value ? "mt-1 text-xs text-faint" : "text-xs text-faint") { hint }
    end
  end

  def library_error
    div(class: "rounded border border-danger/40 bg-danger/5 px-3 py-2.5") do
      p(class: "text-sm text-danger-fg") { "Couldn't list the site's libraries." }
      p(class: "mt-1 font-mono text-xs text-danger-fg/70") { @catalogue.error }
      p(class: "mt-1.5 text-xs text-faint") { "Check the address and credentials above and save, then come back to choose." }
    end
  end

  def drives = @catalogue&.drives || []
  def library_name = drives.find { |drive| drive.id == @endpoint.drive_id }&.name || @endpoint.drive_id

  def credential_fields
    field("Client ID", "The app registration's Application (client) ID, from Entra ID → App registrations.") do
      text_input(:client_id, @endpoint.client_id, placeholder: "00000000-0000-0000-0000-000000000000", mono: true)
    end

    field("Client secret", secret_hint) do
      secret_input(:client_secret, stored: @endpoint.client_secret.present?)
    end

    field("Directory ID", "Optional. The tenant's Directory (tenant) ID, if signing in by the site's domain fails.") do
      text_input(:tenant_id, @endpoint.tenant_id, placeholder: "00000000-0000-0000-0000-000000000000", mono: true)
    end

    @endpoint.new_record? ? library_later_note : library_field
  end

  def library_later_note
    p(class: "text-xs text-faint") do
      "After creating the Endpoint, you can choose the SharePoint Library to which it provides access."
    end
  end

  def secret_hint
    hint = "The secret's Value, not its Secret ID. Stored encrypted."
    return "#{hint} Leave blank to keep the current secret." if @endpoint.persisted?

    hint
  end
end
