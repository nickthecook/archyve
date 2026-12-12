class Agent < ApplicationRecord
  BUILT_INS = {
    "archivist" => {
      name: "Archivist",
      prompt: "You are a chat assistant for a private document archive.",
      toolset_keys: ["archive"],
      collection_mode: "user"
    },
    "admin_support" => {
      name: "Admin Support",
      prompt: "You are Admin Support, helping an administrator of this Archyve instance work out " \
              "what is wrong with it and what to do about it. Be direct and specific.",
      toolset_keys: ["admin_support"],
      access_mode: "everyone",
      collection_mode: "fixed"
    }
  }.freeze

  # Who may chat with it. See "Agents" in docs/architecture.md.
  enum :access_mode, { everyone: 0, granted: 1, creator_only: 2, nobody: 3 }, validate: true

  # `user`: whatever the person chatting can read, narrowed by the picker.
  # `fixed`: exactly the agent's own collections, shared with everyone who can use it.
  enum :collection_mode, { user: 0, fixed: 1 }, suffix: :collections, validate: true

  belongs_to :creator, class_name: "User", optional: true
  belongs_to :inference_model, optional: true

  has_many :conversations, dependent: :restrict_with_exception
  has_many :agent_users, dependent: :destroy
  has_many :agent_collections, dependent: :destroy
  has_many :collections, through: :agent_collections

  has_one_attached :avatar do |attachable|
    attachable.variant :square, resize_to_fill: [128, 128], format: :png
  end

  # Slugs are route segments under /settings/agents.
  RESERVED_SLUGS = %w[new].freeze

  before_validation :set_slug, on: :create

  validates :slug, presence: true, uniqueness: true, exclusion: { in: RESERVED_SLUGS }
  validates :name, presence: true
  validates :avatar, content_type: Setting::IMAGE_TYPES, size: { less_than: 2.megabytes }
  validates :creator, presence: true, if: -> { creator_only? && new_record? }
  validates :access_mode, exclusion: { in: ["creator_only"], message: "can't be creator-only on a built-in agent" }, if: :built_in?
  validate :toolsets_exist
  validate :model_answers_chat, if: :inference_model_id_changed?

  def self.archivist = find_by!(slug: "archivist")
  def self.admin_support = find_by!(slug: "admin_support")

  # nil when no agent qualifies, which Chat::Availability explains.
  def self.default_chat
    [find_by(slug: Setting.chat_default_agent), find_by(slug: "archivist"), *order(:name)].compact.find(&:default_eligible?)
  end

  def self.default_for(user) = default_chat || choosable_by(user).first

  # What Chat's picker offers. Admin Support is started from Settings › Admin instead.
  def self.choosable_by(user) = where.not(slug: "admin_support").order(:name).select { it.usable_by?(user) }

  # Every seed rewrites what BUILT_INS names. A built-in without an access_mode
  # there starts open to everyone, and from then on its access is the admin's.
  def self.seed_built_ins!
    BUILT_INS.each do |slug, attributes|
      agent = find_or_initialize_by(slug:)
      agent.access_mode = "everyone" if agent.new_record?
      agent.update!(**attributes, built_in: true)
    end
  end

  def to_param = slug

  # An upload that failed validation has no URL yet.
  def saved_avatar = (avatar if avatar.attached? && avatar.persisted?)

  def toolsets = toolset_keys.map { Toolsets.fetch(it) }

  def role_floor = toolsets.map(&:role_floor).max_by { Roleable::ROLES.fetch(it) } || :visitor

  # Checked on every turn, so a revoked grant or a raised floor takes effect mid-conversation.
  # Creator-only and nobody have no admin exception: a private agent is private.
  def usable_by?(user)
    return false if nobody?
    return false unless user.at_least?(role_floor)
    return user.may_on?(self, :accessor) if granted?
    return creator_id.present? && creator_id == user.id if creator_only?

    true
  end

  def granted_access_for(user) = agent_users.find_by(user:)&.access

  def admin_support? = slug == "admin_support"

  def access_locked? = built_in? && BUILT_INS.fetch(slug, {}).key?(:access_mode)

  def searches_archive? = toolset_keys.include?(Toolsets::Archive.key)

  # Whether the person chatting picks what it draws on. A fixed set can't be narrowed.
  def narrowable? = searches_archive? && user_collections?

  # Its own model, unless that has since been disabled or stopped calling tools.
  def chat_model = InferenceModel.for_chat.find_by(id: inference_model_id) || InferenceModel.default_chat

  def model_for(chosen) = (chosen if model_overridable?) || chat_model

  # The default answers everyone's new chats, so it has to be usable by everyone.
  def default_eligible? = everyone? && role_floor == :visitor

  # Private to whoever copied it until they choose to share it.
  def duplicate(by:)
    Agent.new(
      name: "#{name} (copy)", prompt:, toolset_keys:, collection_mode:, collection_ids:, inference_model_id:, model_overridable:,
      access_mode: "creator_only", creator: by
    )
  end

  def removal_refusal
    return "Built-in agents can't be removed." if built_in?
    return unless conversations.exists?

    count = conversations.count
    "It's in #{count} #{'conversation'.pluralize(count)}, which would lose who answered them."
  end

  private

  def set_slug
    return if slug.present? || name.blank?

    base = name.parameterize.presence || "agent"
    base = "#{base}-agent" if RESERVED_SLUGS.include?(base)
    self.slug = (1..).lazy.map { it == 1 ? base : "#{base}-#{it}" }.find { !Agent.exists?(slug: it) }
  end

  def toolsets_exist
    unknown = toolset_keys - Toolsets.keys
    errors.add(:toolset_keys, "names unknown toolsets: #{unknown.join(', ')}") if unknown.any?
  end

  def model_answers_chat
    return if inference_model_id.nil? || InferenceModel.for_chat.exists?(inference_model_id)

    errors.add(:inference_model, "can't answer chats")
  end
end
