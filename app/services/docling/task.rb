module Docling
  # A conversion docling-serve is holding, as its status endpoint reports it.
  # `position` is the task's place in docling's own queue, while it has one.
  Task = Data.define(:id, :status, :position) do
    def self.from(body)
      new(id: body.fetch("task_id"), status: body.fetch("task_status"), position: body["task_position"])
    end

    def queued? = status == "pending"
    def started? = status == "started"
    def succeeded? = status == "success"
    def failed? = status == "failure"
    def finished? = succeeded? || failed?
  end
end
