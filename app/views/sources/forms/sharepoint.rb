# frozen_string_literal: true

class Views::Sources::Forms::Sharepoint < Views::Sources::Form
  include Views::Sources::Forms::FolderPicker

  def self.new_heading = "Add a SharePoint library"

  def self.new_blurb
    "Archyve reads the folders you pick, including everything in their subfolders, and keeps the archive matching them."
  end

  def self.edit_blurb
    "Unticking a folder doesn't delete anything you filed by hand: its files stop being fed, and the ones only this source put in a collection are retired."
  end

  private

  def type_fields
    field("Folders to sync", "Browse in and tick as many as you like. Everything inside is taken, and stays in step as files are added and removed.") do
      next no_library if @source.endpoint.present? && @source.drive_id.blank?

      folder_picker
    end
  end

  def new_server_hint = "The SharePoint site, and the app registration Archyve reads it as."

  def server_extras = browse_button

  def server_picker_data
    {
      controller: "browse-on-change",
      action: "change->browse-on-change#browse",
      browse_on_change_clears_value: ["source[folders][]"].to_json
    }
  end

  def browse_button
    browse_to(nil, "Browse", css: button_class(:quiet, "shrink-0"), data: { browse_on_change_target: "browse" })
  end

  def no_library
    note do
      p(class: "text-sm text-fg") { "#{@source.endpoint.name} has no library chosen yet." }
      p(class: "mt-1 text-xs text-faint") { "An admin picks one under Settings → Endpoints, and then its folders appear here." }
    end
  end

  def root_label = @catalogue&.library || "Library"
  def empty_root_text = "No folders in this library."

  def catalogue_error_hint
    "Check the endpoint's site address, and that its app registration has been granted this site, then Browse again."
  end
end
