defmodule DIY.Accounts do
  @moduledoc """
  The accounts (docs/design.md, "An account"). A person signs in with a
  link that the app sends by email, or with a password that the person
  adds in the page of the account. An account keeps saved houses
  (`DIY.Accounts.SavedHouse`): the `DATA` of the link of a shared house
  (`DIY.Share`). So a person can open a house again on any device, with
  no long link to keep.

  The code comes from `mix phx.gen.auth` of Phoenix 1.8 (with Argon2),
  with these changes:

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
  def get_user_by_email(email) when is_binary(email), do: Repo.get_by(User, email: email)

  @doc """
  The account with this email address and this password, or nil. The
  time of the answer is the same with no account (`User.valid_password?/2`).
  """
  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = Repo.one(from(u in User.with_hash(), where: u.email == ^email))
    if User.valid_password?(user, password), do: %{user | hashed_password: nil}
  end

  @doc """
  The account of an email address. An address with no account gets a
  new account, which its first link confirms. A bad address gives the
  changeset with the errors.

  First the accounts that nobody confirmed go: an account with no
  confirmed address, with no link of the last 15 minutes. So the app
  does not keep the address of a person who did not ask for an account.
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
  only then can the person change the email address or the password, or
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

  @doc "The changeset of a new password (`User.password_changeset/3`)."
  def change_user_password(user, attrs \\ %{}, opts \\ []),
    do: User.password_changeset(user, attrs, opts)

  @doc """
  Sets a new password. All the tokens of the account go: each session
  ends. It gives the account and the tokens, so that the open pages of
  these sessions close (`DIYWeb.UserAuth.disconnect_sessions/1`).
  """
  def update_user_password(user, attrs) do
    user
    |> User.password_changeset(attrs)
    |> update_user_and_delete_all_tokens()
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
  - An account with no confirmed address and a password: an error. The
    app never makes such an account, and a link must not sign in to it:
    the person who set the password can be a different person.
  """
  def login_user_by_magic_link(token) do
    case UserToken.verify_magic_link_token_query(token) do
      {:ok, query} -> query |> Repo.one() |> login()
      :error -> {:error, :not_found}
    end
  end

  defp login(found) do
    case found do
      {%User{confirmed_at: nil} = user, _token} ->
        if Repo.exists?(
             from(u in User, where: u.id == ^user.id and not is_nil(u.hashed_password))
           ),
           do: {:error, :unconfirmed_password},
           else: user |> User.confirm_changeset() |> update_user_and_delete_all_tokens()

      # Two clicks of one link: only the request that deletes the token
      # signs in.
      {user, token} ->
        deleted = Repo.delete_all(from(t in UserToken, where: t.id == ^token.id))
        if deleted == {1, nil}, do: {:ok, {user, []}}, else: {:error, :not_found}

      nil ->
        {:error, :not_found}
    end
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
    Repo.insert!(user_token)
    UserNotifier.deliver_update_email_instructions(user, url.(token))
  end

  @doc """
  Sends the link to sign in. For an account with no confirmed address, the
  email tells that the link makes the account. `url` makes the link from
  the token.
  """
  def deliver_login_instructions(%User{} = user, url) when is_function(url, 1) do
    {token, user_token} = UserToken.build_email_token(user, "login")
    Repo.insert!(user_token)
    UserNotifier.deliver_login_instructions(user, url.(token))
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
          do: Repo.insert(changeset),
          else: {:error, :many}
    end
  end

  # The accounts with no confirmed address and no link of the last 15
  # minutes go: first their tokens, then the accounts. A stop between the
  # two leaves an account with no token, which the next call deletes.
  defp delete_unconfirmed do
    minutes = UserToken.login_minutes()

    recent =
      from(t in UserToken,
        where: t.user_id == parent_as(:user).id and t.inserted_at > ago(^minutes, "minute")
      )

    ids =
      Repo.all(
        from(u in User,
          as: :user,
          where: is_nil(u.confirmed_at) and u.inserted_at < ago(^minutes, "minute"),
          where: not exists(recent),
          select: u.id
        )
      )

    Repo.delete_all(from(t in UserToken, where: t.user_id in ^ids))
    Repo.delete_all(from(u in User, where: u.id in ^ids))
  end

  @doc "The most saved houses of one account."
  def max_houses, do: @max_houses

  @doc "Deletes a saved house of the account. A house of a different account stays."
  def delete_house(%Scope{user: %User{id: id}}, house_id) do
    Repo.delete_all(from(h in SavedHouse, where: h.user_id == ^id and h.id == ^house_id))
    :ok
  end

  # The new values first, then the tokens go: after a stop between the
  # statements, the old sessions stay, and the next change ends them. All
  # the tokens of the account go, also a token of a sign-in between the
  # read and the delete.
  defp update_user_and_delete_all_tokens(changeset) do
    with {:ok, user} <- Repo.update(changeset) do
      tokens = Repo.all_by(UserToken, user_id: user.id)
      Repo.delete_all(from(t in UserToken, where: t.user_id == ^user.id))
      {:ok, {%{user | hashed_password: nil}, tokens}}
    end
  end
end
