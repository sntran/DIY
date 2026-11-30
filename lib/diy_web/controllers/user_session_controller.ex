defmodule DIYWeb.UserSessionController do
  @moduledoc """
  The forms of the sessions (`DIYWeb.UserAuth`): sign in with the token of
  a link, sign out, and delete the account.
  """
  use Phoenix.Controller, formats: [:html]
  use Gettext, backend: DIY.Gettext
  use DIYWeb, :verified_routes

  alias DIY.Accounts
  alias DIYWeb.UserAuth

  @doc "Signs in with the token of a link."
  def create(conn, %{"user" => %{"token" => token} = params}) when is_binary(token) do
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

  # A form with no token: the same answer as a bad token.
  def create(conn, _params) do
    conn
    |> put_flash(:error, gettext("This link ended, or it is not correct. Ask for a new link."))
    |> redirect(to: ~p"/users/log-in")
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
