class HomeController < ApplicationController
  def index
    render Views::Home::Index.new(
      stats: stats,
      unavailable: Chat::Availability.reason_for(Current.user)
    )
  end

  private

  def stats
    {
      collections: Collection.count,
      documents: Document.count,
      last_chat: nil
    }
  end
end
