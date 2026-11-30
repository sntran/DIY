import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/diy start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :diy, DIYWeb.Endpoint, server: true
end

# The tests use the port of config/test.exs (4002).
if config_env() != :test do
  config :diy, DIYWeb.Endpoint, http: [port: String.to_integer(System.get_env("PORT", "4000"))]
end

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :diy, DIYWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/diy_web/router\.ex$"E,
        ~r"lib/diy_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  # The database of the short links (DIY.Links). On Cloudflare, the host
  # sends the SQL to the SQLite storage of the Durable Object, and the path
  # is not used. Else `.release.json` of beam.com gives DATABASE_PATH.
  config :diy, DIY.Repo, database: System.get_env("DATABASE_PATH", "/tmp/diy.db"), pool_size: 1

  # The emails of the accounts (DIY.Mailer.Cloudflare). In the Worker,
  # each email goes to the port /env/SENDMAIL (sendmail.js), with the
  # binding EMAIL of Cloudflare Email Service. It needs no secret.
  # SENDMAIL_PORT changes the port, and an empty value turns it off.
  # Without the port, SENDMAIL_URL and SENDMAIL_TOKEN give the REST API of
  # Cloudflare Email Service.
  config :diy, DIY.Mailer,
    adapter: DIY.Mailer.Cloudflare,
    port: System.get_env("SENDMAIL_PORT", "/env/SENDMAIL"),
    url: System.get_env("SENDMAIL_URL"),
    token: System.get_env("SENDMAIL_TOKEN")

  # The address of the links in the emails (DIYWeb.UserAuth.mail_url/1):
  # never the host of a request. A Preview sets MAIL_URL to "": then the
  # links have the host of the endpoint (the host of the first request).
  mail_url = System.get_env("MAIL_URL", "https://diy.mkfifo.com")
  config :diy, :mail_url, if(mail_url == "", do: nil, else: mail_url)

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  config :diy, DIYWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      # In the Durable Object, the bridge of BEAM.com gives one listener:
      # 100 acceptors (the default) are 200 processes that only wait.
      thousand_island_options: [num_acceptors: 4]
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :diy, DIYWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :diy, DIYWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end
