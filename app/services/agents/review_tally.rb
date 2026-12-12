module Agents
  # A review is any feedback; one that is only a comment counts as a review but not towards the share rated good.
  ReviewTally = Data.define(:good, :bad, :total) do
    def self.for(agent)
      counts = Feedback.joins(message: :conversation).where(conversations: { agent_id: agent.id }).group(:rating).count
      new(good: counts.fetch("up", 0), bad: counts.fetch("down", 0), total: counts.values.sum)
    end

    def rated = good + bad

    def share_good = rated.zero? ? nil : good.fdiv(rated)
  end
end
