Rails.application.routes.draw do
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Sign in and out. No password-reset routes: no SMTP is configured and there
  # is no public signup, so an admin sets passwords — and with Keycloak now
  # owning normal sign-in, local accounts are break-glass anyway.
  resource :session, only: [:new, :create, :destroy]

  # Single sign-on. The initiate is a POST so forgery protection covers it; the
  # callback is the GET Keycloak redirects back to. Both refuse unless SSO is
  # configured. See docs/architecture.md.
  post "sso", to: "sso_sessions#create", as: :sso_sign_in
  get "sso/callback", to: "sso_sessions#callback", as: :sso_callback

  # Your own account: the only place a non-admin changes their own password.
  # Reached from the account menu in the top bar, not from Settings — Settings
  # is administration, which most people can't see.
  resource :account, only: [:show, :update] do
    resources :api_keys, only: [:create, :destroy]
  end

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check
  # 503 when a queue has ready work no live worker will take.
  get "up/queues" => "queue_health#show", as: :queue_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  resources :collections, only: [:index, :show, :create, :update, :destroy], param: :slug do
    # A user adding/removing a document to/from this collection (manual
    # memberships only; source rows are retracted at the source).
    resources :documents, only: [:create, :destroy], controller: "collection_memberships"
    # Who may use this collection, people and groups both. Admin-only: a
    # curator builds a collection, an admin decides who sees it.
    resources :people, only: [:index, :create, :update, :destroy], controller: "collection_users"
    resources :groups, only: [:create, :update, :destroy], controller: "collection_groups"
    # Which sources feed this collection. Lives here, not on the source,
    # because it decides what this collection's readers see.
    resources :sources, only: [:create, :destroy], controller: "collection_sources"
  end
  # Downloading is open to any signed-in user; browsing the archive is not.
  # That asymmetry is deliberate — a reader reaches a document through a chat
  # citation or a search result, not by enumerating the shelf.
  # `destroy` is a purge — the document leaves every collection and the archive —
  # so it lives here rather than under a collection, which owns memberships only.
  resources :documents, only: [:index, :show, :create, :destroy] do
    get :download, on: :member
    # POST because it starts work, not a page — same reasoning as a source's
    # "Sync now".
    post :reprocess, on: :member
  end
  # "Unsorted" is a derived view (docs in no collection), not a collection — its
  # own top-level route so it never collides with a collection slug.
  get "unsorted", to: "unsorted#index"
  post "unsorted/assign", to: "unsorted#assign", as: :assign_unsorted
  # The other thing to do with a selection. A POST like `assign` because both are
  # submissions of the same form.
  post "unsorted/purge", to: "unsorted#purge", as: :purge_unsorted
  get "search", to: "search#index"
  # The section is "Chat"; the records are conversations. `path:` keeps the URL
  # reading the way the nav does without naming the model something it isn't.
  # Only its author can reach a conversation here; admins read it through
  # Settings › Review, which names no one.
  resources :conversations, only: [:index, :show, :create, :destroy], path: "chat" do
    # Asking is creating a message; the answer is a job, not a response body.
    resources :messages, only: [:create] do
      resource :feedback, only: [:update]
    end
  end
  # The manual, rendered from help/ in the repo. `format: false` because an
  # image's extension is part of its path.
  get "help(/*path)", to: "help#show", as: :help, format: false
  get "settings", to: "settings#index"
  # The living style guide (docs/design.md renders itself here). Admin-only: it
  # is a maker's tool, but it ships so the deployed app can be checked against
  # its own rules.
  get "styleguide", to: "styleguide#index"
  # Solid Queue's dashboard — queues, running/failed jobs, retry/discard.
  # Admin-only via MissionControlJobsBaseController.
  mount MissionControl::Jobs::Engine, at: "/jobs"
  # Administration. Admin-only, and distinct from /account above.
  namespace :settings do
    resources :api_keys, only: [:index, :show, :destroy]
    # The records Archyve keeps, as rows — the way into the generated model
    # pages below. Distinct from the settings that produce them.
    get "admin", to: "admin#index"
    # Every answer and what was said about it, without saying who asked.
    get "review", to: "reviews#index"
    get "review/chats/:id", to: "reviews#show", as: :review_chat
    post "review/chats/:id/lock", to: "chat_locks#create", as: :review_chat_lock
    delete "review/chats/:id/lock", to: "chat_locks#destroy"
    resources :users, except: [:show] do
      resources :collection_grants, only: [:create, :destroy], controller: "user_grants", defaults: { kind: "collection" }
      resources :source_grants, only: [:create, :destroy], controller: "user_grants", defaults: { kind: "source" }
    end
    # Listed on the People page (Settings::UsersController#index), so no index of their own.
    resources :groups, only: [:create, :show, :update, :destroy] do
      resources :members, only: [:create, :destroy], controller: "group_users"
    end
    resources :agents do
      post :duplicate, on: :member
      resources :people, only: [:index, :create, :update, :destroy], controller: "agent_users"
    end
    resource :default_agent, only: [:update]
    # The instance purpose, edited on the Agents page because it goes into every agent's prompt.
    resource :purpose, only: [:update]
    resource :branding, only: [:show, :update]
    # Instance-wide on/off switches, flipped from the settings index itself —
    # too small each to be worth a page. Update-only: there is nothing to show
    # that the index doesn't already.
    resource :preferences, only: [:update]
    # Which chat model a new conversation starts on, chosen at the top of the
    # Inference page. Update-only, like preferences: the page it posts from is
    # the only thing there is to show.
    resource :default_model, only: [:update]
    # What was recorded while debug.record_api_calls was on. Read-only: rows
    # expire on their own, so there is nothing here to edit or tidy up.
    resources :api_calls, only: [:index, :show]
    # Where Archyve sends prompts. Under Settings rather than beside Sources:
    # a source is content, an inference server is system administration, and
    # only an admin has any business repointing the app at a different LLM.
    resources :inference_servers do
      # Both POSTs because they do something rather than show something.
      # "Check" is synchronous — one HTTP call with one outcome — unlike a
      # source sync, which is a job.
      post :check, on: :member
      get :discover, on: :member
      post :import, on: :member
      # A model without a server is meaningless, so it is managed inside one.
      resources :models, only: [:new, :create, :edit, :update, :destroy],
        controller: "inference_models"
    end
    # The servers sources pull from, and the credentials for them. Here rather
    # than beside Sources because it is IT's job: a curator curates what a
    # collection contains, an admin holds the token that reaches the wiki.
    resources :endpoints do
      # A POST because it does something — one call to the server, recorded.
      post :access, on: :member
    end
  end
  # Sources sit with the content they produce, not under Settings — managing
  # them is a content job, and Settings is heading towards admin-only.
  # "Sync now" is a POST because it starts work, not a page.
  resources :sources do
    post :sync, on: :member
    post :stop_sync, on: :member
    # Re-extract what this source already produced, from the files already
    # stored. Not a sync: nothing is fetched.
    post :reprocess, on: :member
    post :cancel_reprocess, on: :member
    # Who may manage this source. Not who may read its documents — that is
    # decided by the collections it feeds.
    resources :people, only: [:index, :create, :update, :destroy], controller: "source_users"
    resources :groups, only: [:create, :update, :destroy], controller: "source_groups"
  end

  # Key-authenticated JSON, for scripts and integrations. /v1 is kept free for an
  # OpenAI-compatible API.
  namespace :api do
    get "tools", to: "tools#index"
    post "tools/:name", to: "tools#run", as: :tool
  end

  # The landing: the archive corridor with search as the way in.
  root "home#index"
end
