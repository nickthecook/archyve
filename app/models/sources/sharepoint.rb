module Sources
  # Files in folders picked from one document library of a SharePoint site,
  # reached through an Endpoints::Sharepoint.
  #
  # Walks the picked folders rather than reading the library's /delta feed:
  # Sources::Sync wants every item on every scan, and delta's one advantage is
  # reporting only what changed. Identity is Graph's item id, which survives a
  # move or rename, so neither costs a re-ingest.
  class Sharepoint < Source
    # Folder rows share the run's items with Sync's failure rows, which are keyed
    # by Graph item id.
    FOLDER_ROW = "folder:".freeze

    # Folders are paths from the root of the endpoint's library: what was
    # picked, never its expansion, as with Sources::Nextcloud.
    store_accessor :config, :folders

    Catalogue = Data.define(:library, :at, :directories, :error)

    validate :endpoint_must_have_a_library, if: :endpoint
    validates :folders, presence: true
    validate :folders_must_be_relative_paths, if: -> { folders.present? }

    def self.endpoint_type = Endpoints::Sharepoint
    def self.supports_sync? = true
    def self.resumable_scan? = true
    def self.user_creatable? = true
    def self.filters_extensions? = true
    def self.user_accessible_links? = true
    def self.type_label = "SharePoint"
    def self.form_component = Views::Sources::Forms::Sharepoint

    def self.description
      "Files in folders you pick from a SharePoint document library, including everything in their subfolders. " \
        "Read, never written."
    end

    def location = endpoint&.base_url

    def folders=(value)
      super(Array(value).filter_map { |entry| normalize_folder(entry) }.uniq)
    end

    def selected_folders = Array(folders)

    def drive_id = endpoint&.drive_id

    def catalogue(at: nil)
      here = normalize_folder(at).to_s
      return Catalogue.new(library: nil, at: here, directories: [], error: nil) if drive_id.blank?

      library = graph.drive(drive_id).name
      directories = graph.list(drive_id, here).select(&:directory?)

      Catalogue.new(library:, at: here, directories:, error: nil)
    rescue StandardError => e
      Rails.logger.error("source #{id} could not list #{endpoint.name}: #{e.class}: #{e.message}")
      Catalogue.new(library:, at: here, directories: [], error: "#{e.class}: #{e.message}")
    end

    # The run's pending folder rows are its position. A folder is marked listed
    # only once all its files are handed over, so a pass broken off part-way
    # through one lists it again on the next.
    def each_item(run)
      return enum_for(:each_item, run) unless block_given?

      enqueue_folders(run, selected_folders)

      while (row = run.items.pending.order(:id).first)
        run.checkpoint!
        entries = graph.list(drive_id, row.external_id.delete_prefix(FOLDER_ROW))
        enqueue_folders(run, entries.select(&:directory?).map(&:path))

        unreconciled_files(run, entries).each { |entry| yield item_for(entry) }
        row.listed!
      end
    end

    def read(external_id) = graph.read(drive_id, external_id)

    def filename_for(document) = document.title

    def document_url(document) = document.url

    private

    def graph
      @graph ||= endpoint.graph
    end

    def normalize_folder(entry)
      return entry unless entry.is_a?(String)

      entry.strip.delete_prefix("/").delete_suffix("/").presence
    end

    # Seeded from the picks on every pass, so a folder picked mid-scan is still
    # reached. Already-known folders are absorbed by the unique index.
    def enqueue_folders(run, paths)
      return if paths.empty?

      rows = paths.map { |path| { external_id: "#{FOLDER_ROW}#{path}" } }
      run.items.insert_all(rows, unique_by: [:source_sync_id, :external_id])
    end

    def unreconciled_files(run, entries)
      files = entries.select { |entry| !entry.directory? && eligible?(entry) }
      reconciled = documents.where(last_seen_sync: run, external_id: files.map(&:id)).pluck(:external_id).to_set

      files.reject { |entry| reconciled.include?(entry.id) }
    end

    def eligible?(entry)
      EXTRACTABLE_EXTENSIONS.include?(File.extname(entry.name).downcase) && !entry.size.to_i.zero?
    end

    def item_for(entry)
      Item.new(
        external_id: entry.id,
        version: entry.version.to_s,
        title: entry.name,
        content_type: Marcel::MimeType.for(name: entry.name),
        byte_size: entry.size,
        path: File.dirname(entry.path).then { |directory| directory unless directory == "." },
        url: entry.web_url,
        metadata: { "modified_at" => entry.modified_at }.compact,
        skip_reason: size_skip_reason(entry.size)
      )
    end

    def endpoint_must_have_a_library
      return unless endpoint.is_a?(Endpoints::Sharepoint) && drive_id.blank?

      errors.add(:endpoint, "has no library chosen yet")
    end

    def folders_must_be_relative_paths
      return if selected_folders.all? { |folder| folder.is_a?(String) && folder.exclude?("..") }

      errors.add(:folders, "must each be a folder path inside the library, with no ..")
    end
  end
end
