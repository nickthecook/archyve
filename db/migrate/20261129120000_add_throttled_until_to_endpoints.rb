class AddThrottledUntilToEndpoints < ActiveRecord::Migration[8.1]
  def change
    add_column :endpoints, :throttled_until, :datetime
  end
end
