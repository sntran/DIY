defmodule DIYWeb.UserLive.SettingsTest do
  use DIYWeb.ConnCase

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import DIY.AccountsFixtures

  alias DIY.Accounts
  alias DIY.Accounts.{Scope, User}
  alias DIY.Repo

  @moduletag :db

  setup %{conn: conn} do
    :ets.delete_all_objects(DIY.Accounts.Limit)
    user = user_fixture()
    # The email of the fixture, which made the account.
    assert_email_sent()
    %{conn: log_in_user(conn, user), user: user, scope: Scope.for_user(user)}
  end

  defp old(conn, user) do
    log_in_user(build_conn(), user,
      token_authenticated_at: DateTime.add(DateTime.utc_now(:second), -30, :minute)
    )
    |> then(fn new -> %{new | secret_key_base: conn.secret_key_base} end)
  end

  test "a person with no sign-in goes to the page to sign in" do
    assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(build_conn(), ~p"/users/settings")
  end

  describe "the saved houses" do
    test "with no house, the page tells how to save one", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/users/settings")
      assert html =~ "You have no saved houses."
    end

    test "a saved house opens with its long link, and a delete removes it", %{
      conn: conn,
      scope: scope
    } do
      {:ok, house} = Accounts.save_house(scope, house_attrs(name: "Our house"))
      {:ok, view, html} = live(conn, ~p"/users/settings")
      assert html =~ "Our house"
      assert html =~ ~s(href="/s/#{house.data}")

      html = view |> element("#house-#{house.id} button") |> render_click()
      refute html =~ "Our house"
      assert Accounts.list_houses(scope) == []
    end
  end

  describe "the forms of a recent sign-in" do
    test "an old sign-in shows only the link to sign in again", %{conn: conn, user: user} do
      {:ok, _view, html} = live(old(conn, user), ~p"/users/settings")
      assert html =~ "sign in again"
      refute html =~ "email-form"
      refute html =~ "delete-account"
    end

    test "a new address gets the link to change the address", %{conn: conn, user: user} do
      {:ok, view, html} = live(conn, ~p"/users/settings")
      assert html =~ "Delete my account"

      html =
        view
        |> form("#email-form", user: %{email: "new@example.com"})
        |> render_submit()

      assert html =~ "We sent a link to the new address."
      assert_email_sent(subject: "Change the email address of your account")
      assert Accounts.get_user_by_email(user.email)
    end

    test "a bad address shows the errors", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/users/settings")
      html = view |> element("#email-form") |> render_change(%{user: %{email: "with spaces"}})
      assert html =~ "An email address has one @ and no spaces."

      html = view |> form("#email-form", user: %{email: user.email}) |> render_submit()
      assert html =~ "This is your email address now."
      assert_no_email_sent()
    end

    test "the limit and an error of the email service show a notice", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/users/settings")

      for _ <- 1..5,
          do: view |> form("#email-form", user: %{email: "a@example.com"}) |> render_submit()

      html = view |> form("#email-form", user: %{email: "a@example.com"}) |> render_submit()
      assert html =~ "The app sent too many emails today."

      Application.put_env(:diy, DIY.Mailer, adapter: DIY.Mailer.Cloudflare)
      on_exit(fn -> Application.put_env(:diy, DIY.Mailer, adapter: Swoosh.Adapters.Test) end)
      html = view |> form("#email-form", user: %{email: "b@example.com"}) |> render_submit()
      assert html =~ "The app cannot send the email now."
    end

    test "a new password goes to the controller", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/users/settings")

      html =
        view
        |> element("#password-form")
        |> render_change(%{user: %{password: "short", password_confirmation: "other"}})

      assert html =~ "Use 12 characters or more."
      assert html =~ "The two passwords are not the same."

      html = view |> form("#password-form", user: %{password: "short"}) |> render_submit()
      assert html =~ "Use 12 characters or more."

      form =
        form(view, "#password-form",
          user: %{
            email: user.email,
            password: "new valid password",
            password_confirmation: "new valid password"
          }
        )

      render_submit(form)
      conn = follow_trigger_action(form, conn)
      assert redirected_to(conn) == ~p"/users/settings"
      assert Accounts.get_user_by_email_and_password(user.email, "new valid password")
    end
  end

  describe "the link to change the address" do
    setup %{user: user} do
      email = unique_user_email()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_update_email_instructions(%{user | email: email}, user.email, url)
        end)

      %{token: token, email: email}
    end

    test "changes the address once", %{conn: conn, user: user, token: token, email: email} do
      {:error, {:live_redirect, %{to: "/users/settings", flash: flash}}} =
        live(conn, ~p"/users/settings/confirm-email/#{token}")

      assert flash["info"] == "Your email address is changed."
      assert Repo.get!(User, user.id).email == email

      {:error, {:live_redirect, %{flash: flash}}} =
        live(conn, ~p"/users/settings/confirm-email/#{token}")

      assert flash["error"] == "This link ended, or it is not correct. Ask for a new link."
    end
  end
end
