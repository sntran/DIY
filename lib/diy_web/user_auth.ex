defmodule DIYWeb.UserAuth do
  @moduledoc """
  The sessions of the accounts (`DIY.Accounts`), from `mix phx.gen.auth`.

  - The cookie of the session (`_diy_key`) has the token of the session.
  - With "Stay signed in", the cookie `_diy_remember_me` has it too, for
    14 days. A token of more than 1 day gets a new token at the next
    request, and the old token goes. So the session ends 13 to 14 days
    after the last visit.
  - A new token always takes the place of the old token of the browser.
    The old token of the same person ends in 5 minutes, so a request at
    the same time still works; the session keeps it, and a sign-out ends
    both at once. The old token of a different person ends at once.
  - The open pages of an account listen to one topic
    (`users_sessions:ID`). A sign-out closes them all; a page of a
    session that still has its token opens again at once.
  - A LiveView gets `:current_scope` (`on_mount/4`): the scope of the
    person, or nil.
  - The links of the emails start with the address of the app
    (`mail_url/1`), never with the host of a request: a person must not
    get a link to a different site.
  """
  use Gettext, backend: DIY.Gettext

  import Plug.Conn
  import Phoenix.Controller

  alias DIY.Accounts
  alias DIY.Accounts.{Scope, UserToken}

  @remember_me_cookie "_diy_remember_me"
  @remember_me_options [
    sign: true,
    secure: true,
    max_age: UserToken.session_days() * 24 * 60 * 60,
    same_site: "Lax"
  ]

  # A session token of this age gets a new token at the next request.
  @reissue_days 1

  # The pages to sign in and of the account. They are plain paths: the
  # check of a verified path runs when the module compiles, and the count
  # of the tests does not see it (the tests open these routes).
  @log_in "/users/log-in"
  @account "/users/settings"

  @doc """
  The full URL of a path of a link in an email: the address of the app
  (`config :diy, :mail_url`), else the URL of the endpoint.
  """
  def mail_url(path), do: (Application.get_env(:diy, :mail_url) || DIYWeb.Endpoint.url()) <> path

  @doc """
  Signs the person in, and goes to the page of `:user_return_to` of the
  session, or to the page of the account.
  """
  def log_in_user(conn, user, params \\ %{}) do
    return_to = get_session(conn, :user_return_to)

    conn
    |> create_or_extend_session(user, params)
    |> delete_session(:user_return_to)
    |> redirect(to: return_to || @account)
  end

  @doc """
  Signs the person out: the token goes, the open pages of the session
  close, and the session starts again with no data.
  """
  def log_out_user(conn) do
    for key <- [:user_token, :old_user_token],
        token = get_session(conn, key),
        do: Accounts.delete_user_session_token(token)

    if live_socket_id = get_session(conn, :live_socket_id),
      do: DIYWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})

    conn
    |> renew_session(nil)
    |> delete_resp_cookie(@remember_me_cookie, @remember_me_options)
    |> redirect(to: "/")
  end

  @doc """
  A plug: it puts `:current_scope` in the assigns, from the token of the
  session or of the cookie "remember me".
  """
  def fetch_current_scope_for_user(conn, _opts) do
    with {token, conn} <- ensure_user_token(conn),
         {user, inserted_at} <- Accounts.get_user_by_session_token(token) do
      conn
      |> assign(:current_scope, Scope.for_user(user))
      |> put_topic(user.id)
      |> reissue(user, inserted_at)
    else
      nil -> assign(conn, :current_scope, nil)
    end
  end

  defp ensure_user_token(conn) do
    if token = get_session(conn, :user_token) do
      {token, conn}
    else
      conn = fetch_cookies(conn, signed: [@remember_me_cookie])

      if token = conn.cookies[@remember_me_cookie],
        do:
          {token, conn |> put_session(:user_token, token) |> put_session(:user_remember_me, true)}
    end
  end

  # A token that a newer token took the place of (a request at the same
  # time) gets no new token.
  defp reissue(conn, user, inserted_at) do
    old? = DateTime.diff(DateTime.utc_now(:second), inserted_at, :day) >= @reissue_days

    if old? and not Accounts.retired_session_token?(get_session(conn, :user_token)),
      do: create_or_extend_session(conn, user, %{}),
      else: conn
  end

  # A new token in the session, and in the cookie "remember me" when the
  # person asks for it. A new sign-in starts a new session, with no data
  # of the old one: so a session that a different person made cannot
  # become the session of the account.
  #
  # The old token of the browser goes. When the person changes, the open
  # pages of the person before close. "Stay signed in" stays only for the
  # same person.
  defp create_or_extend_session(conn, user, params) do
    old_token = get_session(conn, :user_token)
    old_topic = get_session(conn, :live_socket_id)
    same? = same_user?(conn, user)
    remember_me = same? and get_session(conn, :user_remember_me) == true
    token = Accounts.generate_user_session_token(user)

    conn = end_old_token(conn, old_token, same?)
    if old_topic && !same?, do: DIYWeb.Endpoint.broadcast(old_topic, "disconnect", %{})

    conn
    |> renew_session(same?)
    |> put_session(:user_token, token)
    |> put_topic(user.id)
    |> remember(token, params, remember_me)
  end

  # The old token of the same person ends in 5 minutes: a request that
  # comes at the same time with it still works. The session keeps it, so
  # a sign-out ends it at once. The token of a different person ends now.
  defp end_old_token(conn, nil, _same?), do: conn

  defp end_old_token(conn, old_token, true) do
    Accounts.retire_session_token(old_token)
    put_session(conn, :old_user_token, old_token)
  end

  defp end_old_token(conn, old_token, false) do
    Accounts.delete_user_session_token(old_token)
    conn
  end

  defp same_user?(conn, user),
    do: match?(%Scope{user: %{id: id}} when id == user.id, conn.assigns[:current_scope])

  # The same person keeps the session: the open tabs keep their token of
  # forgery.
  defp renew_session(conn, true), do: conn

  defp renew_session(conn, _same?) do
    delete_csrf_token()

    conn
    |> configure_session(renew: true)
    |> clear_session()
  end

  defp remember(conn, token, %{"remember_me" => "true"}, _remember_me),
    do: write_cookie(conn, token)

  defp remember(conn, token, _params, true), do: write_cookie(conn, token)
  defp remember(conn, _token, _params, _remember_me), do: conn

  defp write_cookie(conn, token) do
    conn
    |> put_session(:user_remember_me, true)
    |> put_resp_cookie(@remember_me_cookie, token, @remember_me_options)
  end

  # The topic of the open pages of the account (`live_socket_id`). The
  # session changes only when the topic changes.
  defp put_topic(conn, user_id) do
    topic = topic(user_id)

    if get_session(conn, :live_socket_id) == topic,
      do: conn,
      else: put_session(conn, :live_socket_id, topic)
  end

  @doc """
  Closes the open pages of the accounts of these tokens. A page of a
  session that still has its token opens again at once.
  """
  def disconnect_sessions(tokens) do
    tokens
    |> Enum.map(& &1.user_id)
    |> Enum.uniq()
    |> Enum.each(&DIYWeb.Endpoint.broadcast(topic(&1), "disconnect", %{}))
  end

  defp topic(user_id), do: "users_sessions:#{user_id}"

  @doc """
  The hooks of a LiveView:

  - `:mount_current_scope`: puts `:current_scope` in the assigns: the
    scope of the person, or nil.
  - `:require_authenticated`: the same, and a person with no account goes
    to the page to sign in.
  """
  def on_mount(:mount_current_scope, _params, session, socket),
    do: {:cont, mount_current_scope(socket, session)}

  def on_mount(:require_authenticated, _params, session, socket) do
    socket = mount_current_scope(socket, session)

    if socket.assigns.current_scope do
      {:cont, socket}
    else
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(:error, gettext("Sign in to see this page."))
       |> Phoenix.LiveView.redirect(to: @log_in)}
    end
  end

  defp mount_current_scope(socket, session) do
    Phoenix.Component.assign_new(socket, :current_scope, fn ->
      with token when is_binary(token) <- session["user_token"],
           {user, _inserted_at} <- Accounts.get_user_by_session_token(token) do
        Scope.for_user(user)
      else
        _none -> nil
      end
    end)
  end

  @doc "A plug: a person with no account goes to the page to sign in."
  def require_authenticated_user(conn, _opts) do
    if conn.assigns.current_scope do
      conn
    else
      conn
      |> put_flash(:error, gettext("Sign in to see this page."))
      |> return_to()
      |> redirect(to: @log_in)
      |> halt()
    end
  end

  defp return_to(%{method: "GET"} = conn),
    do: put_session(conn, :user_return_to, current_path(conn))

  defp return_to(conn), do: conn
end
