defmodule DIY.DataCase do
  @moduledoc """
  The case of a test that uses the database of the short links
  (`DIY.Links`) and of the accounts (`DIY.Accounts`). Each test checks out
  a connection of the sandbox, so its rows go away at its end. The test
  gets each email of the app (`DIY.Stubs.email/0`).
  """
  use ExUnit.CaseTemplate

  using do
    quote do
      import Ecto.Changeset, only: [get_change: 2]
      import DIY.DataCase, only: [errors_on: 1]
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(DIY.Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    DIY.Stubs.email()
  end

  @doc """
  The errors of a changeset, for each field: the keys of the messages
  (`DIY.Accounts.User`). They have no values.
  """
  def errors_on(changeset), do: Ecto.Changeset.traverse_errors(changeset, &elem(&1, 0))
end
