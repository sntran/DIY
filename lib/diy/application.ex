defmodule DIY.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      # The database of the short links and of the accounts. The guard runs
      # the migrations of the tables, and keeps the counts of the short
      # links of today (DIY.Links).
      DIY.Repo,
      DIY.Links.Guard,
      # The delete of the accounts that nobody confirmed. The tests start
      # their own (config/test.exs).
      sweep(),
      {Phoenix.PubSub, name: DIY.PubSub},
      # The work in the background: the emails to change an address
      # (DIYWeb.UserLive.Settings).
      {Task.Supervisor, name: DIY.Tasks},
      # The data of the public services: the weather and the utility areas.
      DIY.Cache,
      # Start to serve requests, typically the last entry
      DIYWeb.Endpoint
    ]

    children = Enum.reject(children, &is_nil/1)

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: DIY.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp sweep do
    if Application.get_env(:diy, DIY.Accounts.Sweep, true), do: DIY.Accounts.Sweep
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    DIYWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
