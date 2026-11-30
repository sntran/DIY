defmodule DIY.Accounts.Sweep do
  @moduledoc """
  Deletes the accounts that nobody confirmed (`DIY.Accounts.delete_unconfirmed/0`)
  at the start, and then each minute while the VM runs. So the address of
  a person who did not ask for an account goes soon after the 15 minutes
  of its link. When the Durable Object sleeps, nothing runs: its next
  start deletes them first.

  An error of the storage (for example a table that is not ready) waits
  for the next minute: the log tells only the kind of the error.
  """
  use GenServer

  require Logger

  @doc """
  Starts the sweep. The option `every` is the time between two sweeps in
  milliseconds (60,000 by default).
  """
  def start_link(opts),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @impl true
  def init(opts) do
    send(self(), :sweep)
    {:ok, Keyword.get(opts, :every, 60_000)}
  end

  @impl true
  def handle_info(:sweep, every) do
    try do
      DIY.Accounts.delete_unconfirmed()
    rescue
      error -> Logger.warning("The sweep of the accounts failed (#{inspect(error.__struct__)})")
    end

    Process.send_after(self(), :sweep, every)
    {:noreply, every}
  end
end
