defmodule DIY.Accounts.Limit do
  @moduledoc """
  The limits of the emails of the accounts in a day (UTC). An email costs
  money, and a person must not send many emails to an address that is not
  theirs: 500 a day for all the persons, 5 a day to one address, and 20 a
  day from one IP address.

  The counts are in the table `email_counts` (`DIY.Accounts.Migration`),
  not in the memory of the VM: a Durable Object that sleeps, or a new
  deploy, does not start them again.

  - The counts go up one at a time: all the persons, the IP address, and
    then the email address. Each step is one statement (an upsert that
    gives the new count): two requests at the same time cannot both get
    the last email. At the first count over its limit, the counts that
    went up go down again, and a row at 0 goes. So a refused try leaves
    no new row.
  - Each count, and each sweep (`DIY.Accounts.Sweep`), deletes the rows
    of the days before (one statement).
  - The key of an email address and of an IP address is an HMAC with a
    key from the secret key base: the table keeps no address.

  These limits let one person stop the sign-in of a different address for
  a day (5 requests), and 25 networks of 64 bits stop all the new
  sign-ins for a day. The open sessions stay open. A challenge before an
  email (for example Cloudflare Turnstile) can stop it later.
  """
  use Ecto.Schema

  import Ecto.Query

  alias DIY.Repo

  @limits %{"email_all" => 500, "email_from" => 20, "email_to" => 5}

  @primary_key false
  schema "email_counts" do
    field(:kind, :string, primary_key: true)
    field(:key, :string, primary_key: true)
    field(:day, :integer, primary_key: true)
    field(:count, :integer)
  end

  @doc """
  Counts one email to `email` from the key of an IP address. It gives
  `:ok`, or `{:error, :many}` and counts nothing. With no IP address, it
  gives `{:error, :many}`.
  """
  def email(email, address, today \\ Date.utc_today())
  def email(_email, nil, _today), do: {:error, :many}

  def email(email, address, today) do
    day = Date.to_gregorian_days(today)
    delete_old(today)

    take(
      [{"email_all", "all"}, {"email_from", hash(address)}, {"email_to", hash(normal(email))}],
      day,
      []
    )
  end

  @doc """
  Deletes the counts of the days before `today`. Each count calls it, and
  the sweep calls it each minute (`DIY.Accounts.delete_unconfirmed/0`)
  while the VM runs: so a key stays at most one day, also with no new
  count. After a sleep of the Durable Object, the first sweep deletes
  them.
  """
  def delete_old(today \\ Date.utc_today()) do
    day = Date.to_gregorian_days(today)
    Repo.delete_all(from(c in __MODULE__, where: c.day < ^day))
    :ok
  end

  defp take([], _day, _taken), do: :ok

  defp take([{kind, key} | rest], day, taken) do
    row = %__MODULE__{kind: kind, key: key, day: day, count: 1}

    %{count: count} =
      Repo.insert!(row,
        on_conflict: [inc: [count: 1]],
        conflict_target: [:kind, :key, :day],
        returning: [:count]
      )

    if count <= @limits[kind] do
      take(rest, day, [{kind, key} | taken])
    else
      Enum.each([{kind, key} | taken], &give_back(&1, day))
      {:error, :many}
    end
  end

  defp give_back({kind, key}, day) do
    row = from(c in __MODULE__, where: c.kind == ^kind and c.key == ^key and c.day == ^day)
    Repo.update_all(row, inc: [count: -1])
    Repo.delete_all(from(c in row, where: c.count <= 0))
  end

  defp normal(email), do: email |> String.trim() |> String.downcase()

  defp hash(text) do
    secret = Application.fetch_env!(:diy, DIYWeb.Endpoint)[:secret_key_base]
    key = :crypto.mac(:hmac, :sha256, secret, "diy email limit")

    :crypto.mac(:hmac, :sha256, key, text)
    |> binary_part(0, 16)
    |> Base.url_encode64(padding: false)
  end
end
