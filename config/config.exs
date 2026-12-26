# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

# The scope of a person with an account (DIY.Accounts.Scope), for the
# generators of Phoenix.
config :diy, :scopes,
  user: [
    default: true,
    module: DIY.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:user, :id],
    schema_key: :user_id,
    schema_type: :id,
    schema_table: :users,
    test_data_fixture: DIY.AccountsFixtures,
    test_setup_helper: :register_and_log_in_user
  ]

config :diy,
  namespace: DIY,
  ecto_repos: [DIY.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configure the endpoint
config :diy, DIYWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: DIYWeb.ErrorHTML],
    layout: false
  ],
  pubsub_server: DIY.PubSub,
  live_view: [signing_salt: "qA6hSwSl"]

# The languages of the pages (DIY.Gettext and DIYWeb.Locale).
config :diy, DIY.Gettext, default_locale: "en", allowed_locales: ~w(en es vi)

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  diy: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ],
  # pdf.js, for the reader of an EFL: a file of its own, that the page
  # loads only when the person opens an EFL (assets/js/efl.js).
  pdf: [
    args: ~w(js/pdf.js --bundle --target=es2022 --outdir=../priv/static/assets/js),
    cd: Path.expand("../assets", __DIR__)
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  diy: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# The JSON of Phoenix and LiveView: the module of Elixir.
config :phoenix, :json_library, JSON

# The largest body that Web reads in full, for example the answer of a
# service (DIY.Fetch): the VM has 128 MB. The relay has a smaller limit for
# the body of a request (DIYWeb.Router).
config :web, max_body_size: 8_000_000

# The emails of the accounts (DIY.Mailer). In development, the log shows
# each email. The adapter of production is in config/runtime.exs. No
# adapter of the app uses the HTTP client of Swoosh.
config :diy, DIY.Mailer, adapter: Swoosh.Adapters.Logger, log_full_email: true
config :swoosh, :api_client, false

# The sender of the emails. Cloudflare Email Service sends only from a
# domain of the account: mkfifo.com.
config :diy, :mail_from, {"Small Steps Home", "noreply@mkfifo.com"}

# The logs of Phoenix and LiveView show no password, no shared house and
# no token. The parameter `data` of the link of a shared house is the
# house (docs/design.md, "The link"). The parameter `token` signs in to an
# account (DIY.Accounts).
config :phoenix, :filter_parameters, ["password", "data", "token"]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
