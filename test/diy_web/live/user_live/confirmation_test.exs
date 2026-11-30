defmodule DIYWeb.UserLive.ConfirmationTest do
  use DIYWeb.ConnCase

  import Phoenix.LiveViewTest
  import DIY.AccountsFixtures

  alias DIY.Accounts.User
  alias DIY.Repo

  @moduletag :db

  defp token(user) do
    extract_user_token(fn url -> DIY.Accounts.deliver_login_instructions(user, url) end)
  end

  test "the link of a new account makes the account when the person clicks", %{conn: conn} do
    user = unconfirmed_user_fixture()
    token = token(user)
    {:ok, view, html} = live(conn, ~p"/users/log-in/#{token}")
    assert html =~ "Make your account"
    assert html =~ "If this is not your email address, do not click"
    assert html =~ "Stay signed in on this device for 14 days"
    # The link alone does not confirm the account.
    refute Repo.get!(User, user.id).confirmed_at

    form = form(view, "#confirm-form", user: %{token: token, remember_me: true})
    conn = submit_form(form, conn)

    assert redirected_to(conn) == ~p"/users/settings"
    assert conn.resp_cookies["_diy_remember_me"]
    assert Repo.get!(User, user.id).confirmed_at

    # The link works once.
    {:error, {:live_redirect, %{to: "/users/log-in", flash: flash}}} =
      live(build_conn(), ~p"/users/log-in/#{token}")

    assert flash["error"] == "This link ended, or it is not correct. Ask for a new link."
  end

  test "the link of an account signs in", %{conn: conn} do
    user = user_fixture()
    {:ok, view, html} = live(conn, ~p"/users/log-in/#{token(user)}")
    assert html =~ "Sign in"
    refute html =~ "Make my account"

    form = form(view, "#confirm-form")
    conn = submit_form(form, conn)
    assert get_session(conn, :user_token)
  end

  test "the same person who is signed in gets no box to stay signed in; a different person gets it",
       %{conn: conn} do
    user = user_fixture()
    conn = log_in_user(conn, user)
    {:ok, _view, html} = live(conn, ~p"/users/log-in/#{token(user)}")
    refute html =~ "Stay signed in"

    other = user_fixture()
    {:ok, _view, html} = live(conn, ~p"/users/log-in/#{token(other)}")
    assert html =~ "Stay signed in"
  end

  test "a bad token goes to the page to sign in", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
             live(conn, ~p"/users/log-in/invalid-token")
  end
end
