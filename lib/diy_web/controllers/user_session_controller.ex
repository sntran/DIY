defmodule DIYWeb.UserSessionController do
  @moduledoc """
  The forms of the sessions (`DIYWeb.UserAuth`): sign in with the token of
  a link or with a password, set a new password, sign out, and delete
  the account.
  """
  use Phoenix.Controller, formats: [:html]
  use Gettext, backend: DIY.Gettext
  use DIYWeb, :verified_routes

  alias DIY.Accounts
  alias DIY.Accounts.Limit
  alias DIYWeb.UserAuth

  @doc "Signs in with the token of a link, or with an email address and a password."
  def create(conn, %{"user" => %{"token" => token} = params}) do
    case Accounts.login_user_by_magic_link(token) do
      {:ok, {user, tokens}} ->
        UserAuth.disconnect_sessions(tokens)

        conn
        |> put_flash(:info, gettext("You are signed in."))
        |> UserAuth.log_in_user(user, params)

      {:error, _reason} ->
        conn
        |> put_flash(
          :error,
          gettext("This link ended, or it is not correct. Ask for a new link.")
        )
        |> redirect(to: ~p"/users/log-in")
    end
  end

  def create(conn, %{"user" => %{"email" => email, "password" => password} = params}) do
    with :ok <- Limit.password(email, DIYWeb.Address.key(conn.remote_ip)),
         %Accounts.User{} = user <- Accounts.get_user_by_email_and_password(email, password) do
      conn
      |> put_flash(:info, gettext("You are signed in."))
      |> UserAuth.log_in_user(user, params)
    else
      # The same answer with no account: the page does not tell who has
      # an account.
      nil ->
        failed(conn, email, gettext("The email address or the password is not correct."))

      {:error, :many} ->
        failed(conn, email, gettext("Too many tries today. Use a link by email."))
    end
  end

  defp failed(conn, email, message) do
    conn
    |> put_flash(:error, message)
    |> put_flash(:email, String.slice(email, 0, 160))
    |> redirect(to: ~p"/users/log-in")
  end

  @doc """
  Sets a new password: each session ends, and this browser gets a new
  session. Only a recent sign-in can do it.
  """
  def update_password(conn, %{"user" => params}) do
    user = conn.assigns.current_scope.user

    with true <- Accounts.sudo_mode?(user),
         {:ok, {user, tokens}} <- Accounts.update_user_password(user, params) do
      UserAuth.disconnect_sessions(tokens)

      conn
      |> put_session(:user_return_to, ~p"/users/settings")
      |> put_flash(:info, gettext("Your new password is set."))
      |> UserAuth.log_in_user(user, params)
    else
      _no ->
        conn
        |> put_flash(
          :error,
          gettext("The app did not change the password. Sign in again, then try again.")
        )
        |> redirect(to: ~p"/users/settings")
    end
  end

  @doc "Signs out."
  def delete(conn, _params) do
    conn
    |> put_flash(:info, gettext("You are signed out."))
    |> UserAuth.log_out_user()
  end

  @doc """
  Deletes the account and its saved houses, then signs out. Only a recent
  sign-in can do it.
  """
  def delete_account(conn, _params) do
    scope = conn.assigns.current_scope

    if Accounts.sudo_mode?(scope.user) do
      {:ok, tokens} = Accounts.delete_user(scope)
      UserAuth.disconnect_sessions(tokens)

      conn
      |> put_flash(:info, gettext("Your account and its saved houses are deleted."))
      |> UserAuth.log_out_user()
    else
      conn
      |> put_flash(:error, gettext("Sign in again to delete your account."))
      |> redirect(to: ~p"/users/log-in")
    end
  end
end
