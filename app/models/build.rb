# What this running copy of Archyve was built from. The image build sets both;
# anything run from a checkout has neither.
module Build
  def self.version = ENV.fetch("ARCHYVE_VERSION", nil).presence || "development"
  def self.revision = ENV.fetch("ARCHYVE_REVISION", nil).presence&.first(7)
  def self.label = [version, ("(#{revision})" if revision)].compact.join(" ")
end
