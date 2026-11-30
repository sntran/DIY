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

    test "a form with no token, or a token that is not text, gets the same answer", %{conn: conn} do
      for params <- [%{}, %{"user" => %{"token" => %{"a" => "b"}}}] do
        conn = post(conn, ~p"/users/log-in", params)
        assert redirected_to(conn) == ~p"/users/log-in"

        assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
                 "This link ended, or it is not correct. Ask for a new link."
      end
    end

    test "a bad token goes back to the page to sign in", %{conn: conn} do
      conn = post(conn, ~p"/users/log-in", %{"user" => %{"token" => "invalid"}})

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "This link ended, or it is not correct. Ask for a new link."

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
