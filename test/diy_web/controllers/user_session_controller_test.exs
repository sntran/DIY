defmodule DIYWeb.UserSessionControllerTest do
  use DIYWeb.ConnCase

  import DIY.AccountsFixtures

  alias DIY.Accounts
  alias DIY.Accounts.{Scope, User}
  alias DIY.Repo

  @moduletag :db

  setup do
    :ets.match_delete(DIY.Accounts.Limit, {{:_, :_, :_}, :_})
    %{unconfirmed_user: unconfirmed_user_fixture(), user: user_fixture()}
  end

  # A signed-in page shows the link to the account in its foot.
  defp signed_in?(conn) do
    html = conn |> get(~p"/") |> html_response(200)
    html =~ ~s(id="account-link" href="/users/settings")
  end

  describe "POST /users/log-in with a password" do
    test "signs in, and goes to the page of the account", %{conn: conn, user: user} do
      user = set_password(user)

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/users/settings"
      refute conn.resp_cookies["_diy_remember_me"]
      assert signed_in?(conn)
    end

    test "stay signed in writes the cookie, and the page of return_to opens", %{
      conn: conn,
      user: user
    } do
      user = set_password(user)

      conn =
        conn
        |> init_test_session(user_return_to: "/foo/bar")
        |> post(~p"/users/log-in", %{
          "user" => %{
            "email" => user.email,
            "password" => valid_user_password(),
            "remember_me" => "true"
          }
        })

      assert conn.resp_cookies["_diy_remember_me"]
      assert redirected_to(conn) == "/foo/bar"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == "You are signed in."
    end

    test "a bad password, and no account, give the same answer", %{conn: conn, user: user} do
      for email <- [user.email, "nobody@example.com"] do
        conn =
          post(conn, ~p"/users/log-in", %{"user" => %{"email" => email, "password" => "bad"}})

        assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
                 "The email address or the password is not correct."

        assert Phoenix.Flash.get(conn.assigns.flash, :email) == email
        assert redirected_to(conn) == ~p"/users/log-in"
      end
    end

    test "an address gets 20 tries in a day", %{conn: conn, user: user} do
      user = set_password(user)
      params = %{"user" => %{"email" => user.email, "password" => "bad"}}
      for _ <- 1..20, do: post(conn, ~p"/users/log-in", params)

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "Too many tries today. Use a link by email."

      refute get_session(conn, :user_token)
    end
  end

  describe "POST /users/log-in with the token of a link" do
    test "signs in", %{conn: conn, user: user} do
      {token, _hashed_token} = generate_user_magic_link_token(user)
      conn = post(conn, ~p"/users/log-in", %{"user" => %{"token" => token}})

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/users/settings"
      assert signed_in?(conn)
    end

    test "confirms an account with no confirmed address", %{conn: conn, unconfirmed_user: user} do
      {token, _hashed_token} = generate_user_magic_link_token(user)
      conn = post(conn, ~p"/users/log-in", %{"user" => %{"token" => token}})

      assert get_session(conn, :user_token)
      assert Repo.get!(User, user.id).confirmed_at
      assert signed_in?(conn)
    end

    test "a bad token goes back to the page to sign in", %{conn: conn} do
      conn = post(conn, ~p"/users/log-in", %{"user" => %{"token" => "invalid"}})

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "This link ended, or it is not correct. Ask for a new link."

      assert redirected_to(conn) == ~p"/users/log-in"
    end
  end

  describe "POST /users/update-password" do
    test "sets the password after a recent sign-in, and ends the other sessions", %{
      conn: conn,
      user: user
    } do
      other = Accounts.generate_user_session_token(user)

      conn =
        conn
        |> log_in_user(user)
        |> post(~p"/users/update-password", %{
          "user" => %{
            "email" => user.email,
            "password" => "new valid password",
            "password_confirmation" => "new valid password"
          }
        })

      assert redirected_to(conn) == ~p"/users/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == "Your new password is set."
      assert Accounts.get_user_by_email_and_password(user.email, "new valid password")
      refute Accounts.get_user_by_session_token(other)
      assert get_session(conn, :user_token)
    end

    test "a bad password goes back with its errors", %{conn: conn, user: user} do
      conn =
        conn
        |> log_in_user(user)
        |> post(~p"/users/update-password", %{
          "user" => %{"password" => "short", "password_confirmation" => "other"}
        })

      assert redirected_to(conn) == ~p"/users/settings"

      error = Phoenix.Flash.get(conn.assigns.flash, :error)
      assert error =~ "The two passwords are not the same."
      assert error =~ "Use 12 characters or more."
    end

    test "an old sign-in changes nothing", %{conn: conn, user: user} do
      conn =
        conn
        |> log_in_user(user,
          token_authenticated_at: DateTime.add(DateTime.utc_now(:second), -30, :minute)
        )
        |> post(~p"/users/update-password", %{
          "user" => %{"email" => user.email, "password" => "new valid password"}
        })

      assert redirected_to(conn) == ~p"/users/log-in"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "Sign in again to change your password."

      refute Accounts.get_user_by_email_and_password(user.email, "new valid password")
    end

    test "needs a sign-in", %{conn: conn} do
      conn = post(conn, ~p"/users/update-password", %{"user" => %{"password" => "x"}})
      assert redirected_to(conn) == ~p"/users/log-in"
    end
  end

  describe "DELETE /users/log-out" do
    test "signs out", %{conn: conn, user: user} do
      conn = conn |> log_in_user(user) |> delete(~p"/users/log-out")
      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :user_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == "You are signed out."
    end

    test "works with no sign-in", %{conn: conn} do
      conn = delete(conn, ~p"/users/log-out")
      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :user_token)
    end
  end

  describe "DELETE /users/account" do
    test "deletes the account and its houses after a recent sign-in", %{conn: conn, user: user} do
      {:ok, _house} = Accounts.save_house(Scope.for_user(user), house_attrs())
      conn = conn |> log_in_user(user) |> delete(~p"/users/account")

      assert redirected_to(conn) == ~p"/"

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "Your account and its saved houses are deleted."

      refute Repo.get(User, user.id)
      refute get_session(conn, :user_token)
    end

    test "an old sign-in must sign in again", %{conn: conn, user: user} do
      conn =
        conn
        |> log_in_user(user,
          token_authenticated_at: DateTime.add(DateTime.utc_now(:second), -30, :minute)
        )
        |> delete(~p"/users/account")

      assert redirected_to(conn) == ~p"/users/log-in"
      assert Repo.get(User, user.id)
    end
  end
end
