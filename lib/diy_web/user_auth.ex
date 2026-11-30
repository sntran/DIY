defmodule DIYWeb.UserAuth do
  @moduledoc """
  The sessions of the accounts (`DIY.Accounts`), from `mix phx.gen.auth`.

  - The cookie of the session (`_diy_key`) has the token of the session.
  - With "Stay signed in", the cookie `_diy_remember_me` has it too, for
    14 days. A token of more than 7 days gets a new token at the next
    request, and the old token goes. So the session ends 14 days after
    the last visit.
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
    max_age: UserToken.session_days() * 24 * 60 * 60,
    same_site: "Lax"
  ]

  # A session token of this age gets a new token at the next request.
  @reissue_days 7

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
    token = get_session(conn, :user_token)
    token && Accounts.delete_user_session_token(token)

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
      |> reissue(user, token, inserted_at)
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
        do: {token, conn |> put_token_in_session(token) |> put_session(:user_remember_me, true)}
    end
  end

  # The new token takes the place of the old one: the old token goes, so
  # a sign-out ends the session.
  defp reissue(conn, user, token, inserted_at) do
    if DateTime.diff(DateTime.utc_now(:second), inserted_at, :day) >= @reissue_days do
      conn = create_or_extend_session(conn, user, %{})
      Accounts.delete_user_session_token(token)
      conn
    else
      conn
    end
  end

  # A new token in the session, and in the cookie "remember me" when the
  # person asks for it. A new sign-in starts a new session, with no data
  # of the old one: so a session that a different person made cannot
  # become the session of the account.
  defp create_or_extend_session(conn, user, params) do
    token = Accounts.generate_user_session_token(user)
    remember_me = get_session(conn, :user_remember_me)

    conn
    |> renew_session(user)
    |> put_token_in_session(token)
    |> remember(token, params, remember_me)
  end

  # The same person keeps the session: the open tabs keep their token of
  # forgery.
  defp renew_session(conn, user)
       when is_struct(conn.assigns.current_scope, Scope) and
              conn.assigns.current_scope.user.id == user.id,
       do: conn

  defp renew_session(conn, _user) do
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

  defp put_token_in_session(conn, token) do
    conn
    |> put_session(:user_token, token)
    |> put_session(:live_socket_id, topic(token))
  end

  @doc "Closes the open pages of the sessions of these tokens."
  def disconnect_sessions(tokens) do
    Enum.each(tokens, fn %{token: token} ->
      DIYWeb.Endpoint.broadcast(topic(token), "disconnect", %{})
    end)
  end

  defp topic(token), do: "users_sessions:#{Base.url_encode64(token)}"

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
