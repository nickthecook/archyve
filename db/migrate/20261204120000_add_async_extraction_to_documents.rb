class AddAsyncExtractionToDocuments < ActiveRecord::Migration[8.1]
  def change
    change_table :documents, bulk: true do |t|
      t.string :wanted_version
      t.integer :dispatch_priority, null: false, default: 10
      t.string :docling_task_id
      t.datetime :claimed_at
      t.string :claimed_from_status
      t.integer :conversion_attempts, null: false, default: 0
      t.integer :await_generation, null: false, default: 0
    end

    add_index :documents, [:source_id, :dispatch_priority, :id],
      name: "index_documents_awaiting_dispatch",
      where: "status = 'pending' OR (wanted_version IS NOT NULL AND status IN ('processed', 'failed'))"

    add_column :source_syncs, :trigger, :string, null: false, default: "scheduled"
  end
end
