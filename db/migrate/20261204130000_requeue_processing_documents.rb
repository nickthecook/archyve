# `processing` belonged to the synchronous pipeline. Whatever was mid-run at the
# upgrade starts again from dispatch.
class RequeueProcessingDocuments < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE documents SET status = 'pending' WHERE status = 'processing'"
  end

  def down; end
end
