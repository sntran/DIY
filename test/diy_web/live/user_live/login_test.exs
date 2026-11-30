defmodule DIYWeb.UserLive.LoginTest do
  use DIYWeb.ConnCase

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import DIY.AccountsFixtures

  alias DIY.Accounts
  alias DIY.Accounts.User
  alias DIY.Repo

  @moduletag :db

  defp ask(view, email) do
    view |> form("#login-email", user: %{email: email}) |> render_submit()
  end

  test "the page tells what an account does, and has only the link by email", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/users/log-in")
    assert html =~ "An account keeps your saved houses."
    assert html =~ "Send me a link"
    refute html =~ "password"
  end

  test "an address with an account gets the email to sign in", %{conn: conn} do
    user = user_fixture()
    # The email of the fixture, which made the account.
    assert_email_sent()
    {:ok, view, _html} = live(conn, ~p"/users/log-in")

    assert ask(view, user.email) =~ "We sent a link to #{user.email}. Open the link to sign in."
    assert_email_sent(subject: "Sign in to Small Steps Home", to: [{"", user.email}])
    assert Repo.get_by!(Accounts.UserToken, user_id: user.id, context: "login")
  end

  test "a new address gets a new account and the same answer", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/users/log-in")

    assert ask(view, "new@example.com") =~ "We sent a link to new@example.com."
    assert_email_sent(subject: "Make your account of Small Steps Home")
    assert %User{confirmed_at: nil} = Accounts.get_user_by_email("new@example.com")
  end

  test "the link of the email goes to the address of the app", %{conn: conn} do
    Application.put_env(:diy, :mail_url, "https://diy.mkfifo.com")
    on_exit(fn -> Application.delete_env(:diy, :mail_url) end)
    {:ok, view, _html} = live(conn, ~p"/users/log-in")
    ask(view, "new@example.com")

    assert_email_sent(fn email ->
      assert email.text_body =~ "https://diy.mkfifo.com/users/log-in/"
    end)
  end

  test "an address with spaces at its ends gets the same answer as the address", %{conn: conn} do
    user = user_fixture()
    assert_email_sent()
    {:ok, view, _html} = live(conn, ~p"/users/log-in")

    assert ask(view, " " <> user.email) =~ "We sent a link to #{user.email}."
    assert_email_sent(subject: "Sign in to Small Steps Home")
  end

  test "a bad address shows the error, and sends nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/users/log-in")
    assert ask(view, "not an address") =~ "An email address has one @ and no spaces."
    assert_no_email_sent()
    refute Accounts.get_user_by_email("not an address")
  end

  test "an address gets 5 emails in a day", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/users/log-in")
    for _ <- 1..5, do: ask(view, "many@example.com")
    assert ask(view, "many@example.com") =~ "The app sent too many emails today."
  end

  test "an error of the email service shows a notice", %{conn: conn} do
    Application.put_env(:diy, DIY.Mailer, adapter: DIY.Mailer.Cloudflare)
    on_exit(fn -> Application.put_env(:diy, DIY.Mailer, adapter: Swoosh.Adapters.Test) end)
    {:ok, view, _html} = live(conn, ~p"/users/log-in")
    assert ask(view, "new@example.com") =~ "The app cannot send the email now."
  end

  test "a person who is signed in signs in again, with the address in the box", %{conn: conn} do
    user = user_fixture()
    {:ok, _view, html} = conn |> log_in_user(user) |> live(~p"/users/log-in")
    assert html =~ "Sign in again"
    assert html =~ ~s(value="#{user.email}")
  end
end
