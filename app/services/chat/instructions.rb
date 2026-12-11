# frozen_string_literal: true

module Chat
  # See "The system prompt" in docs/architecture.md.
  class Instructions
    def self.for(conversation) = new(conversation).to_s

    def initialize(conversation)
      @conversation = conversation
    end

    def to_s
      [@conversation.agent.prompt, *@conversation.toolsets.map(&:instructions), current_time]
        .compact_blank.join("\n\n")
    end

    private

    def current_time
      "The time now is #{Time.current.strftime('%H:%M:%S %Z, %B %-d, %Y')}."
    end
  end
end
