class RemoveInstancePurposeSetting < ActiveRecord::Migration[8.0]
  def up
    execute("DELETE FROM settings WHERE key = 'chat.instance_purpose'")
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
