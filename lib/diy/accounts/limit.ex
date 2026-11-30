defmodule DIY.Accounts.Limit do
  @moduledoc """
  The limits of the emails of the accounts in a day (UTC), in the memory
  of the VM. An email costs money, and a person must not send many emails
  to an address that is not theirs: 500 a day for all the persons, 5 a
  day to one address, and 20 a day from one IP address.

  The key of an email address is an HMAC with a random key of the VM:
  the table keeps no email address, and a list of addresses does not
  find the key of one. The key of an IP address comes from
  `DIYWeb.Address`. The counts and the key go when the VM stops.

  These limits let one person stop the emails of a different address for
  a day (5 requests), and a few networks stop all the emails for a day.
  The sign-in has only the links of the emails, so such an attack stops
  the sign-in of the address for that day. The sessions that are open
  stay open. A challenge before an email (for example Cloudflare
  Turnstile) can stop it later.
  """
  use GenServer

  @limits %{email_all: 500, email_to: 5, email_from: 20}

  @doc false
  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    :ets.new(__MODULE__, [:named_table, :public])
    :ets.insert(__MODULE__, {:key, :crypto.strong_rand_bytes(32)})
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
    do: count([email_all: :all, email_from: address, email_to: hash(email)], today)

  # The counts go up one at a time: all the persons, the IP address, and
  # then the email address. At the first count over its limit, the counts
  # that went up go down again, and a row at 0 goes. So a refused try
  # leaves no new row: the table grows only with the emails that go.
  defp count(keys, today) do
    day = Date.to_gregorian_days(today)
    new_day(day)
    take(for({kind, key} <- keys, do: {{kind, key, day}, @limits[kind]}), [])
  end

  defp take([], _taken), do: :ok

  defp take([{row, max} | rest], taken) do
    if :ets.update_counter(__MODULE__, row, 1, {row, 0}) <= max do
      take(rest, [row | taken])
    else
      for row <- [row | taken] do
        :ets.update_counter(__MODULE__, row, -1)
        :ets.delete_object(__MODULE__, {row, 0})
      end

      {:error, :many}
    end
  end

  # On a new day, the counts of the days before go. Only the first count
  # of a day reads all the table.
  defp new_day(day) do
    if :ets.lookup(__MODULE__, :day) != [{:day, day}] do
      :ets.select_delete(__MODULE__, [{{{:_, :_, :"$1"}, :_}, [{:"/=", :"$1", day}], [true]}])
      :ets.insert(__MODULE__, {:day, day})
    end
  end

  defp hash(email) do
    [{:key, key}] = :ets.lookup(__MODULE__, :key)

    :crypto.mac(:hmac, :sha256, key, String.downcase(String.trim(email)))
    |> binary_part(0, 16)
    |> Base.url_encode64(padding: false)
  end
end
