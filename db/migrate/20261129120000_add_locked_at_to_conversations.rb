class AddLockedAtToConversations < ActiveRecord::Migration[8.1]
  def change
    add_column :conversations, :locked_at, :datetime
    add_reference :conversations, :locked_by, foreign_key: { to_table: :users, on_delete: :nullify }
    add_column :conversations, :lock_reason, :text
  end
end
