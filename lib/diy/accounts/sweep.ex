defmodule DIY.Accounts.Sweep do
  @moduledoc """
  Deletes the accounts that nobody confirmed (`DIY.Accounts.delete_unconfirmed/0`)
  at the start, and then each minute while the VM runs. So the address of
  a person who did not ask for an account goes soon after the 15 minutes
  of its link. When the Durable Object sleeps, nothing runs: the first
  sweep runs soon after its next start (each new account and each
  sign-in also run one). The sweep also deletes the counts of the emails
  of the days before (`DIY.Accounts.Limit.delete_old/1`).

  An error or an exit of the storage (for example a table that is not
  ready) waits for the next minute: the log tells only the kind of the
  error.
  """
  use GenServer

  require Logger

  @doc """
  Starts the sweep. The option `every` is the time between two sweeps in
  milliseconds (60,000 by default). The option `run` is the function of a
  sweep (`DIY.Accounts.delete_unconfirmed/0` by default), for the tests.
  """
  def start_link(opts),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @impl true
  def init(opts) do
    send(self(), :sweep)
    run = Keyword.get(opts, :run, &DIY.Accounts.delete_unconfirmed/0)
    {:ok, {Keyword.get(opts, :every, 60_000), run}}
  end

  @impl true
  def handle_info(:sweep, {every, run} = state) do
    # An error or an exit (for example while DIY.Repo starts again) waits
    # for the next sweep: the sweep never stops, so the supervisor of the
    # app never gets many restarts from it.
    try do
      run.()
    catch
      kind, reason -> Logger.warning("The sweep of the accounts failed (#{kind(kind, reason)})")
    end

    Process.send_after(self(), :sweep, every)
    {:noreply, state}
  end

  # The kind of the error, with no data of an account.
  defp kind(:error, reason) when is_exception(reason), do: inspect(reason.__struct__)
  defp kind(kind, _reason), do: inspect(kind)
end
