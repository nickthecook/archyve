# frozen_string_literal: true

class Views::Documents::Show < Views::Base
  include Phlex::Rails::Helpers::TurboStreamFrom

  def initialize(document:, back:)
    @document = document
    @back = back
  end

  def view_template
    # One level, and it is where you came *from* rather than a fixed place in
    # the app: a document belongs to no one collection. See
    # DocumentsController#back_link.
    breadcrumb([@back.label, @back.href], @document.title)

    div(class: "group/document") do
      document_header

      # Subscribe to the document's stream; the model broadcasts a replace of the
      # Detail region as status advances.
      turbo_stream_from(@document)
      render Views::Documents::Detail.new(document: @document)
    end

    diagnostics if may?(:curator)
  end

  private

  def document_header
    header(class: "mb-8 flex flex-wrap items-start justify-between gap-x-4 gap-y-3") do
      div do
        h1(class: "text-2xl font-semibold tracking-tight") { @document.title }
        p(class: "mt-1 text-sm text-muted") do
          plain(@document.content_type.to_s)
          plain(" · via #{@document.source.name}") if @document.source
        end
      end
      div(class: "flex shrink-0 items-center gap-2") do
        download_button
        reprocess_button if may?(:curator) && !@document.removed? && @document.file.attached?
      end
    end
  end

  # What went wrong, for the person whose job it is to do something about it.
  # Behind the same role the controller enforces on `reprocess` — hiding a
  # control isn't access control, but showing one that bounces you is just a
  # worse control.
  #
  # The second subscription is what keeps the raw error off everyone else's
  # page: the stream name is only ever rendered here, and Turbo signs it.
  def diagnostics
    turbo_stream_from(@document, :diagnostics)
    render Views::Documents::Diagnostics.new(document: @document)
  end

  def download_button
    # Outlined rather than solid: getting a copy *opens* something, it doesn't
    # commit anything.
    render Views::Documents::Access.new(document: @document, class_name: button_class(:outlined))
  end

  # Rendered here rather than inside the broadcast region because it needs a
  # request: a route helper and a CSRF token, neither of which exists when the
  # model renders a region from inside a job. So it follows the region's
  # `data-in-flight` through CSS instead, and the controller refuses a click
  # that slips through.
  def reprocess_button
    form(action: reprocess_document_path(@document), method: "post") do
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      button(type: "submit", class: "#{reprocess_class} #{IN_FLIGHT_DISABLED}") { "Reprocess" }
    end
  end

  IN_FLIGHT_DISABLED = "group-has-[[data-in-flight=true]]/document:pointer-events-none " \
                       "group-has-[[data-in-flight=true]]/document:opacity-40"

  # Solid only once there is something to fix: on a healthy document this is
  # a button you are not meant to reach for.
  def reprocess_class = button_class(@document.failed? ? :solid : :quiet)

  def page_title = @document.title
end
