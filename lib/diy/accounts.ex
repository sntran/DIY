defmodule DIY.Accounts do
  @moduledoc """
  The accounts (docs/design.md, "An account"). A person signs in with a
  link that the app sends by email: an account has no password. An
  account keeps saved houses
  (`DIY.Accounts.SavedHouse`): the `DATA` of the link of a shared house
  (`DIY.Share`). So a person can open a house again on any device, with
  no long link to keep.

  The code comes from `mix phx.gen.auth` of Phoenix 1.8, with these
  changes:

  - No passwords: only the links of the emails.

  - The tables are in `DIY.Accounts.Migration`: the boot makes them.
  - One page signs in and makes an account: an address with no account
    gets a new account, and the link of its email confirms it. An
    account that nobody confirms goes after 15 minutes
    (`user_for_email/1`).
  - The storage of a Durable Object commits each statement alone, and a
    rollback does not undo. Thus each change with more than one statement
    does the steps in an order that is safe when it stops after any step.
  """

  import Ecto.Query, warn: false

  alias DIY.Accounts.{SavedHouse, Scope, User, UserNotifier, UserToken}
  alias DIY.Repo

  # The most saved houses of one account.
  @max_houses 20

  ## The account

  @doc "The account with this email address, or nil."
  def get_user_by_email(email) when is_binary(email),
    do: Repo.get_by(User, email: String.trim(email))

  @doc """
  The account of an email address. An address with no account gets a
  new account, which its first link confirms. A bad address gives the
  changeset with the errors.

  First the accounts that nobody confirmed go (`delete_unconfirmed/0`).
  So the app does not keep the address of a person who did not ask for
  an account.
  """
  def user_for_email(email) when is_binary(email) do
    delete_unconfirmed()

    case get_user_by_email(email) do
      %User{} = user -> {:ok, user}
      nil -> %User{} |> User.email_changeset(%{email: email}) |> Repo.insert()
    end
  end

  @doc """
  True when the person signed in in the last `minutes` (20 by default):
  only then can the person change the email address, or
  delete the account.
  """
  def sudo_mode?(user, minutes \\ -20)

  def sudo_mode?(%User{authenticated_at: ts}, minutes) when is_struct(ts, DateTime),
    do: DateTime.after?(ts, DateTime.add(DateTime.utc_now(), minutes, :minute))

  def sudo_mode?(_user, _minutes), do: false

  @doc "The changeset of a new email address (`User.email_changeset/3`)."
  def change_user_email(user, attrs \\ %{}, opts \\ []),
    do: User.email_changeset(user, attrs, opts)

  @doc """
  Changes the email address of the account to the address of the token of
  a link. Then the tokens of the links to change the address go.
  """
  def update_user_email(user, token) do
    context = "change:#{user.email}"

    with {:ok, query} <- UserToken.verify_change_email_token_query(token, user.id, context),
         %UserToken{sent_to: email} <- Repo.one(query),
         {:ok, user} <- Repo.update(User.email_changeset(user, %{email: email})) do
      Repo.delete_all(from(UserToken, where: [user_id: ^user.id, context: ^context]))
      {:ok, user}
    else
      _ -> {:error, :invalid}
    end
  end

  @doc """
  Deletes the account: its tokens, its saved houses, and then the account.
  It gives the tokens, so that the open pages of its sessions close.
  """
  def delete_user(%Scope{user: %User{id: id}}) do
    tokens = Repo.all_by(UserToken, user_id: id)
    Repo.delete_all(from(t in UserToken, where: t.user_id == ^id))
    Repo.delete_all(from(h in SavedHouse, where: h.user_id == ^id))
    Repo.delete_all(from(u in User, where: u.id == ^id))
    {:ok, tokens}
  end

  ## The sessions

  @doc """
  A new token of a session for the account. The tokens of more than 14
  days go: no token of an email lives longer.
  """
  def generate_user_session_token(user) do
    days = UserToken.session_days()
    Repo.delete_all(from(t in UserToken, where: t.inserted_at < ago(^days, "day")))
    delete_unconfirmed()
    {token, user_token} = UserToken.build_session_token(user)
    Repo.insert!(user_token)
    token
  end

  @doc "The account of a session token and the time of the token, or nil."
  def get_user_by_session_token(token) do
    {:ok, query} = UserToken.verify_session_token_query(token)
    Repo.one(query)
  end

  @doc "True when a newer token took the place of the token (`retire_session_token/1`)."
  def retired_session_token?(token),
    do: Repo.exists?(from(t in UserToken, where: t.token == ^token and t.sent_to == "retired"))

  @doc "The account of the token of a link to sign in, or nil."
  def get_user_by_magic_link_token(token) do
    with {:ok, query} <- UserToken.verify_magic_link_token_query(token),
         {user, _token} <- Repo.one(query) do
      user
    else
      _ -> nil
    end
  end

  @doc """
  Signs in with the token of a link. It gives the account, and the tokens
  of the sessions that end.

  - An account with a confirmed address: the token goes.
  - An account with no confirmed address: the link confirms it, and all
    its tokens go.
  """
  def login_user_by_magic_link(token) do
    case UserToken.verify_magic_link_token_query(token) do
      {:ok, query} -> query |> Repo.one() |> login()
      :error -> {:error, :not_found}
    end
  end

  defp login(found) do
    case found do
      {%User{confirmed_at: nil} = user, token} ->
        confirm(user, token)

      {user, token} ->
        if take_token(token), do: {:ok, {user, []}}, else: {:error, :not_found}

      nil ->
        {:error, :not_found}
    end
  end

  @doc """
  Ends the session of an old token in 5 minutes, when a new token takes
  its place: a request that comes at the same time with the old token
  still works. A token that ends sooner keeps its end.
  """
  def retire_session_token(token) do
    days = UserToken.session_days()
    ends = DateTime.add(DateTime.utc_now(:second), 5 * 60 - days * 24 * 60 * 60)
    tokens = from(t in UserToken, where: t.token == ^token and t.context == "session")
    # `sent_to` is "retired": a request with this token gets no new token.
    retired = from(t in tokens, where: t.inserted_at > ^ends)
    Repo.update_all(retired, set: [inserted_at: ends, sent_to: "retired"])
    :ok
  end

  @doc "Ends the session of a token."
  def delete_user_session_token(token) do
    Repo.delete_all(from(UserToken, where: [token: ^token, context: "session"]))
    :ok
  end

  ## The emails

  @doc """
  Sends the link to change the email address to the new address
  (`user.email`). `url` makes the link from the token.
  """
  def deliver_user_update_email_instructions(%User{} = user, current_email, url)
      when is_function(url, 1) do
    {token, user_token} = UserToken.build_email_token(user, "change:#{current_email}")

    with {:ok, _row} <- insert_email_token(user_token),
         do: UserNotifier.deliver_update_email_instructions(user, url.(token))
  end

  @doc """
  Sends the link to sign in. For an account with no confirmed address, the
  email tells that the link makes the account. `url` makes the link from
  the token.
  """
  def deliver_login_instructions(%User{} = user, url) when is_function(url, 1) do
    {token, user_token} = UserToken.build_email_token(user, "login")

    with {:ok, _row} <- insert_email_token(user_token),
         do: UserNotifier.deliver_login_instructions(user, url.(token))
  end

  # The sweep can delete an account between its read and the insert of a
  # token: then the insert gives an error, not a crash of the page. SQLite
  # does not name the foreign key, so a changeset cannot catch it.
  defp insert_email_token(row), do: insert(row)

  defp insert(row) do
    Repo.insert(row)
  rescue
    Ecto.ConstraintError -> {:error, :gone}
  end

  ## The saved houses

  @doc "The saved houses of the account, the last saved first."
  def list_houses(%Scope{user: %User{id: id}}) do
    Repo.all(
      from(h in SavedHouse, where: h.user_id == ^id, order_by: [desc: h.updated_at, desc: h.id])
    )
  end

  @doc """
  Saves a house: its name and the `DATA` of its link (`DIY.Share`). The
  same `DATA` again changes only the name and the time. An account has
  #{@max_houses} saved houses at most: then it gives `{:error, :many}`.
  """
  def save_house(%Scope{user: %User{id: id}}, attrs) do
    changeset = SavedHouse.changeset(%SavedHouse{user_id: id}, attrs)
    data = Ecto.Changeset.get_field(changeset, :data)

    case Repo.get_by(SavedHouse, user_id: id, data: data || "") do
      %SavedHouse{} = old ->
        old
        |> SavedHouse.changeset(attrs)
        |> Ecto.Changeset.force_change(:updated_at, DateTime.utc_now(:second))
        |> Repo.update()

      nil ->
        if Repo.aggregate(from(h in SavedHouse, where: h.user_id == ^id), :count) < @max_houses,
          do: insert(changeset),
          else: {:error, :many}
    end
  end

  @doc """
  Deletes the accounts with no confirmed address and no link of the last
  15 minutes, then the tokens of no account, then the tokens of the links
  that ended (15 minutes for a sign-in, 1 day for a change of address),
  then the counts of the emails of the days before. A stop after any
  statement leaves only rows that the next call deletes; a token of no
  account is of no use (the queries join the account).
  `DIY.Accounts.Sweep` calls it each minute, and each new account and
  each sign-in call it too. It gives the count of the accounts that went.
  """
  def delete_unconfirmed do
    minutes = UserToken.login_minutes()

    recent =
      from(t in UserToken,
        where: t.user_id == parent_as(:user).id and t.inserted_at > ago(^minutes, "minute")
      )

    # One statement checks and deletes: an account that a link confirms
    # at the same time stays.
    {count, _} =
      Repo.delete_all(
        from(u in User,
          as: :user,
          where: is_nil(u.confirmed_at) and u.inserted_at < ago(^minutes, "minute"),
          where: not exists(recent)
        )
      )

    owner = from(u in User, where: u.id == parent_as(:token).user_id)
    Repo.delete_all(from(t in UserToken, as: :token, where: not exists(owner)))

    # The tokens of the links that ended go too: a token of a change keeps
    # the new address, which can be the address of a different person.
    days = UserToken.change_days()

    Repo.delete_all(
      from(t in UserToken,
        where:
          (t.context == "login" and t.inserted_at < ago(^minutes, "minute")) or
            (like(t.context, "change:%") and t.inserted_at < ago(^days, "day"))
      )
    )

    # Last: the counts of the emails of the days before.
    DIY.Accounts.Limit.delete_old()
    count
  end

  @doc "The most saved houses of one account."
  def max_houses, do: @max_houses

  @doc "Deletes a saved house of the account. A house of a different account stays."
  def delete_house(%Scope{user: %User{id: id}}, house_id) do
    Repo.delete_all(from(h in SavedHouse, where: h.user_id == ^id and h.id == ^house_id))
    :ok
  end

  # Two clicks of one link: only the request that deletes the token signs
  # in.
  defp take_token(token),
    do: Repo.delete_all(from(t in UserToken, where: t.id == ^token.id)) == {1, nil}

  # The first link of an account confirms it, then its token goes, then
  # all its other tokens go: no session from before the confirmation
  # stays. Each step is safe when other statements come between:
  #
  # - The confirmation changes only an account with no confirmation, so
  #   the sweep cannot delete the account after it (`delete_unconfirmed/0`).
  # - Of two clicks of one link, only the request that deletes the token
  #   signs in.
  # - When the sweep deleted the account first, the link gives nothing.
  defp confirm(user, token) do
    now = DateTime.utc_now(:second)
    unconfirmed = from(u in User, where: u.id == ^user.id and is_nil(u.confirmed_at))
    Repo.update_all(unconfirmed, set: [confirmed_at: now, updated_at: now])

    user = take_token(token) && Repo.get(User, user.id)
    if user, do: end_tokens(user), else: {:error, :not_found}
  end

  defp end_tokens(user) do
    tokens = Repo.all_by(UserToken, user_id: user.id)
    Repo.delete_all(from(t in UserToken, where: t.user_id == ^user.id))
    {:ok, {user, tokens}}
  end
end
