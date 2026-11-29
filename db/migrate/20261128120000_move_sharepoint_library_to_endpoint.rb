# Each SharePoint source named its own library; now its endpoint does. Sources
# on one endpoint that read different libraries get a copy of the endpoint per
# extra library, credentials included. Documents are keyed by Graph item id,
# which doesn't depend on the endpoint row, so nothing is re-ingested.
class MoveSharepointLibraryToEndpoint < ActiveRecord::Migration[8.1]
  def up
    libraries_by_endpoint.each do |endpoint_id, drive_ids|
      first, *others = drive_ids
      set_library(endpoint_id, first)

      others.each.with_index(2) do |drive_id, copy|
        copy_id = copy_endpoint(endpoint_id, copy)
        set_library(copy_id, drive_id)
        execute(<<~SQL.squish)
          UPDATE sources SET endpoint_id = #{copy_id}
          WHERE type = 'Sources::Sharepoint' AND endpoint_id = #{endpoint_id} AND config->>'drive_id' = #{quote(drive_id)}
        SQL
      end
    end

    execute("UPDATE sources SET config = config - 'drive_id' WHERE type = 'Sources::Sharepoint'")
  end

  # Copies made on the way up stay, each with its sources: they are valid
  # endpoints either way.
  def down
    execute(<<~SQL.squish)
      UPDATE sources SET config = sources.config || jsonb_build_object('drive_id', endpoints.config->>'drive_id')
      FROM endpoints
      WHERE sources.endpoint_id = endpoints.id AND sources.type = 'Sources::Sharepoint' AND endpoints.config ? 'drive_id'
    SQL
    execute("UPDATE endpoints SET config = config - 'drive_id' WHERE type = 'Endpoints::Sharepoint'")
  end

  private

  def libraries_by_endpoint
    select_rows(<<~SQL.squish).group_by(&:first).transform_values { |rows| rows.map(&:last) }
      SELECT endpoint_id, config->>'drive_id' FROM sources
      WHERE type = 'Sources::Sharepoint' AND endpoint_id IS NOT NULL AND config ? 'drive_id'
      GROUP BY 1, 2 ORDER BY 1, 2
    SQL
  end

  def set_library(endpoint_id, drive_id)
    execute(<<~SQL.squish)
      UPDATE endpoints SET config = config || jsonb_build_object('drive_id', #{quote(drive_id)}::text)
      WHERE id = #{endpoint_id}
    SQL
  end

  def copy_endpoint(endpoint_id, copy)
    select_value(<<~SQL.squish)
      INSERT INTO endpoints (name, type, config, credentials, created_at, updated_at)
      SELECT name || ' (#{copy})', type, config, credentials, now(), now() FROM endpoints WHERE id = #{endpoint_id}
      RETURNING id
    SQL
  end
end
