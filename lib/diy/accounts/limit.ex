defmodule DIY.Accounts.Limit do
  @moduledoc """
  The limits of the emails and of the passwords of the accounts in a day
  (UTC), in the memory of the VM. An email costs money, and a person must
  not send many emails to an address that is not theirs. A password try
  costs a hash of Argon2.

  - The emails: 500 a day for all the persons, 5 a day to one
    address, and 20 a day from one IP address.
  - The password tries: 20 a day for one email address, and 100 a
    day from one IP address.

  A key is a hash: the table keeps no email address, and the key of an IP
  address comes from `DIYWeb.Address`. The counts go when the VM stops.
  """
  use GenServer

  @limits %{
    email_all: 500,
    email_to: 5,
    email_from: 20,
    password_to: 20,
    password_from: 100
  }

  @doc false
  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    :ets.new(__MODULE__, [:named_table, :public])
    {:ok, nil}
  end

  @doc """
  Counts one email to `email` from the key of an IP address. It gives
  `:ok`, or `{:error, :many}` and counts nothing. With no IP address, it
  gives `{:error, :many}`.
  """
  def email(email, address, today \\ Date.utc_today())
  def email(_email, nil, _today), do: {:error, :many}

  def email(email, address, today),
    do: count([email_all: :all, email_to: hash(email), email_from: address], today)

  @doc "Counts one password try, in the same way as `email/3`."
  def password(email, address, today \\ Date.utc_today())
  def password(_email, nil, _today), do: {:error, :many}

  def password(email, address, today),
    do: count([password_to: hash(email), password_from: address], today)

  # All the counts go up. When one is over its limit, all go down again.
  defp count(keys, today) do
    day = Date.to_gregorian_days(today)
    # The counts of the days before today go.
    :ets.select_delete(__MODULE__, [{{{:_, :_, :"$1"}, :_}, [{:"/=", :"$1", day}], [true]}])
    rows = for {kind, key} <- keys, do: {{kind, key, day}, @limits[kind]}
    counts = for {row, max} <- rows, do: :ets.update_counter(__MODULE__, row, 1, {row, 0}) <= max

    if Enum.all?(counts) do
      :ok
    else
      for {row, _max} <- rows, do: :ets.update_counter(__MODULE__, row, -1)
      {:error, :many}
    end
  end

  defp hash(email) do
    :crypto.hash(:sha256, String.downcase(String.trim(email)))
    |> binary_part(0, 16)
    |> Base.url_encode64(padding: false)
  end
end
