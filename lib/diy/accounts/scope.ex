defmodule DIY.Accounts.Scope do
  @moduledoc """
  Who makes a request: the person with an account (`DIY.Accounts.User`),
  or nobody (`nil`). The functions of `DIY.Accounts` that read or change
  the data of an account take a scope: they use only the data of that
  account.
  """

  alias DIY.Accounts.User

  defstruct user: nil

  @type t :: %__MODULE__{user: User.t() | nil}

  @doc "The scope of a person."
  def for_user(%User{} = user), do: %__MODULE__{user: user}
end
