defmodule DIY.Accounts.UserToken do
  @moduledoc """
  A token of an account (`DIY.Accounts`):

  - `"session"`: a signed in browser. The cookie of the session (and the
    cookie "remember me") has the token. It ends after 14 days.
  - `"login"`: the link of an email to sign in. The email has the token,
    and the table has only its hash (SHA-256). It ends after 15 minutes.
  - `"change:EMAIL"`: the link of an email to change the address EMAIL
    to the address `sent_to`. The table has only its hash. It ends after
    1 day: the row keeps the new address, which can be of a different
    person.

  A token of an email is good only for the address that got it: when the
  address of the account changes, the old links stop.
  """
  use Ecto.Schema
  import Ecto.Query
  alias DIY.Accounts.UserToken

  @hash_algorithm :sha256
  @rand_size 32

  # A person who can read the email can sign in with its link. So the
  # link must end soon.
  @magic_link_validity_in_minutes 15
  @change_email_validity_in_days 1
  @session_validity_in_days 14

  @doc "The days of a link to change the address."
  def change_days, do: @change_email_validity_in_days

  @doc "The minutes of a link to sign in."
  def login_minutes, do: @magic_link_validity_in_minutes

  @doc "The days of a session: the cookie \"remember me\" ends after them too."
  def session_days, do: @session_validity_in_days

  schema "users_tokens" do
    field(:token, :binary)
    field(:context, :string)
    field(:sent_to, :string)
    field(:authenticated_at, :utc_datetime)
    belongs_to(:user, DIY.Accounts.User)

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc """
  A new token of a session, and its row. The cookie is signed, so the
  row keeps the token, not a hash. The row lets the app end a session:
  a sign-out ends it, and a delete of the account ends all of them.
  """
  def build_session_token(user) do
    token = :crypto.strong_rand_bytes(@rand_size)
    dt = user.authenticated_at || DateTime.utc_now(:second)
    {token, %UserToken{token: token, context: "session", user_id: user.id, authenticated_at: dt}}
  end

  @doc """
  The query of the account of a session token: `{user, inserted_at}`.
  A token of more than 14 days gives nothing.
  """
  def verify_session_token_query(token) do
    query =
      from(token in by_token_and_context_query(token, "session"),
        join: user in assoc(token, :user),
        where: token.inserted_at > ago(@session_validity_in_days, "day"),
        select: {%{user | authenticated_at: token.authenticated_at}, token.inserted_at}
      )

    {:ok, query}
  end

  @doc """
  A new token for an email, and its row. The email gets the token, and
  the row keeps only its hash: a person who can read the table cannot use
  a link.
  """
  def build_email_token(user, context) do
    build_hashed_token(user, context, user.email)
  end

  defp build_hashed_token(user, context, sent_to) do
    token = :crypto.strong_rand_bytes(@rand_size)
    hashed_token = :crypto.hash(@hash_algorithm, token)

    {Base.url_encode64(token, padding: false),
     %UserToken{
       token: hashed_token,
       context: context,
       sent_to: sent_to,
       user_id: user.id
     }}
  end

  @doc """
  The query of the account of the link of an email to sign in:
  `{user, token}`. The token must be at most 15 minutes old, and the
  account must have the address that got it. A token that is not base64
  gives `:error`.
  """
  def verify_magic_link_token_query(token) do
    case Base.url_decode64(token, padding: false) do
      {:ok, decoded_token} ->
        hashed_token = :crypto.hash(@hash_algorithm, decoded_token)

        query =
          from(token in by_token_and_context_query(hashed_token, "login"),
            join: user in assoc(token, :user),
            where: token.inserted_at > ago(^@magic_link_validity_in_minutes, "minute"),
            where: token.sent_to == user.email,
            select: {user, token}
          )

        {:ok, query}

      :error ->
        :error
    end
  end

  @doc """
  The query of the row of the link of an email to change the address of
  the account `user_id`. The token must be at most 1 day old. A token that is not base64 gives
  `:error`.
  """
  def verify_change_email_token_query(token, user_id, "change:" <> _ = context) do
    case Base.url_decode64(token, padding: false) do
      {:ok, decoded_token} ->
        hashed_token = :crypto.hash(@hash_algorithm, decoded_token)

        query =
          from(token in by_token_and_context_query(hashed_token, context),
            where: token.user_id == ^user_id,
            where: token.inserted_at > ago(@change_email_validity_in_days, "day")
          )

        {:ok, query}

      :error ->
        :error
    end
  end

  defp by_token_and_context_query(token, context) do
    from(UserToken, where: [token: ^token, context: ^context])
  end
end
