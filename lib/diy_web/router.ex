defmodule DIYWeb.Router do
  use DIYWeb, :router

  import DIYWeb.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug DIYWeb.Locale
    plug :fetch_live_flash
    plug :put_root_layout, html: {DIYWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    # The account of the person, or nil (DIYWeb.UserAuth).
    plug :fetch_current_scope_for_user
  end

  # The handlers of the library Web: each one takes a Web.Request and gives
  # a Web.Response. They have no session and no cookie.
  scope "/" do
    # The relay to the cloud of the maker of a power station.
    get "/relay/pecron/stations", Web, DIYWeb.Relay
    post "/relay/pecron/command/:id", Web, handler: DIYWeb.Relay, max_body_size: 1_000

    # The pictures of a shared house (DIY.Share) and of a link of plans
    # (DIY.PlanLink), for the previews of the links.
    get "/s/:data/picture.png", Web, DIYWeb.Pictures
    get "/p/:data/picture.png", Web, DIYWeb.Pictures
  end

  scope "/", DIYWeb do
    pipe_through :browser

    # The language that the person chooses (DIYWeb.Locale). It is a link:
    # it needs no script.
    get "/language/:locale", LanguageController, :update

    # Who made the app, and what it does with the data of a person
    # (DIYWeb.AboutController). It needs no build.
    get "/about", AboutController, :show

    # The signed session keeps the language of the first render
    # (DIYWeb.Locale.live_session/1).
    live_session :build,
      session: {DIYWeb.Locale, :live_session, []},
      on_mount: [
        DIYWeb.Locale,
        {DIYWeb.UserAuth, :mount_current_scope},
        DIYWeb.Device,
        DIYWeb.HomeAssistant,
        DIYWeb.MakerLink
      ] do
      live "/", HomeLive, :front
      live "/inside", HomeLive, :inside
      live "/estimate", HomeLive, :estimate
      live "/power", HomeLive, :power
      live "/plans", HomeLive, :plans
      live "/van", HomeLive, :van
      live "/settings", HomeLive, :settings
      # The page of the link of a shared house (DIY.Share).
      live "/s/:data", HomeLive, :shared
      # The page of a link of plans to compare (DIY.PlanLink).
      live "/p/:data", HomeLive, :plan_link
    end

    # The pages to sign in to an account, and to make one
    # (DIY.Accounts). The link of an email opens /users/log-in/TOKEN.
    live_session :account,
      session: {DIYWeb.Locale, :live_session, []},
      on_mount: [DIYWeb.Locale, {DIYWeb.UserAuth, :mount_current_scope}] do
      live "/users/log-in", UserLive.Login, :new
      live "/users/log-in/:token", UserLive.Confirmation, :new
    end

    post "/users/log-in", UserSessionController, :create
    delete "/users/log-out", UserSessionController, :delete

    # The sign-in page of Home Assistant, in its own tab: it needs no build.
    live_session :sign_in,
      session: {DIYWeb.Locale, :live_session, []},
      on_mount: [DIYWeb.Locale, {DIYWeb.HomeAssistant, :sign_in}] do
      live "/ha/sign-in", SignInLive
    end
  end

  # The page of an account: only for a person who is signed in.
  scope "/", DIYWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :signed_in,
      session: {DIYWeb.Locale, :live_session, []},
      on_mount: [DIYWeb.Locale, {DIYWeb.UserAuth, :require_authenticated}] do
      live "/users/settings", UserLive.Settings, :edit
      live "/users/settings/confirm-email/:token", UserLive.Settings, :confirm_email
    end

    delete "/users/account", UserSessionController, :delete_account
  end
end
