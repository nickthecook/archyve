# frozen_string_literal: true

# Squared off where a person's would be round. Without an uploaded picture it
# shows initials on a tint picked by the slug, which survives a rename.
class Views::AgentAvatar < Components::Base
  TINTS = %w[bg-avatar-1 bg-avatar-2 bg-avatar-3 bg-avatar-4 bg-avatar-5 bg-avatar-6].freeze
  SIZES = { sm: "h-9 w-9 text-base", lg: "h-14 w-14 text-2xl" }.freeze
  SHAPE = "shrink-0 rounded-[28%]"

  def self.tint_for(key) = TINTS[Zlib.crc32(key) % TINTS.size]

  def initialize(agent:, size: :sm, generated: false)
    @agent = agent
    @size = size
    @generated = generated
  end

  def view_template
    if !@generated && (avatar = @agent.saved_avatar)
      img(src: rails_representation_path(avatar.variant(:square), only_path: true), alt: "",
        class: "#{SHAPE} #{SIZES.fetch(@size)} object-cover")
    else
      span(class: "#{SHAPE} #{SIZES.fetch(@size)} #{tint} grid place-items-center font-medium text-fg", aria_hidden: "true") do
        initials
      end
    end
  end

  def initials
    @agent.name.to_s.scan(/[[:alnum:]]+/).first(2).map { it.grapheme_clusters.first }.join.upcase
  end

  private

  def tint = self.class.tint_for(@agent.slug || @agent.name.to_s)
end
