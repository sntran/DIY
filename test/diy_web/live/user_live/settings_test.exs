defmodule DIYWeb.UserLive.SettingsTest do
  use DIYWeb.ConnCase

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import DIY.AccountsFixtures
  import ExUnit.CaptureLog

  alias DIY.Accounts
  alias DIY.Accounts.{Scope, User}
  alias DIY.{Network, Repo}

  @moduletag :db

  setup %{conn: conn} do
    user = user_fixture()
    # The email of the fixture, which made the account.
    assert_email_sent()
    %{conn: log_in_user(conn, user), user: user, scope: Scope.for_user(user)}
  end

  # Test adapters of the mailer that fail.
  defmodule Raise do
    use Swoosh.Adapter
    def deliver(_email, _config), do: raise("the address e@example.com")
  end

  defmodule Exit do
    use Swoosh.Adapter
    def deliver(_email, _config), do: exit(:boom)
  end

  defmodule Other do
    use Swoosh.Adapter
    def deliver(_email, _config), do: {:error, "the address g@example.com"}
  end

  # A test adapter that tells the test, and waits for its message.
  defmodule Slow do
    use Swoosh.Adapter

    def deliver(_email, config) do
      send(config[:test], {:email, self()})
      receive do: (:go -> {:ok, %{}})
    end
  end

  # Sends a change of address, waits for its email, and gives the log.
  defp send_change(view, email) do
    capture_log(fn ->
      html = view |> form("#email-form", user: %{email: email}) |> render_submit()
      assert html =~ "We sent a link to the new address."
      wait_for_emails()
    end)
  end

  # Waits until the emails in the background are done.
  defp wait_for_emails do
    for pid <- Task.Supervisor.children(DIY.Tasks) do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 5_000
    end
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

    test "a delete of a house of a different account, or of a bad id, changes nothing", %{
      conn: conn
    } do
      other = Scope.for_user(user_fixture())
      {:ok, theirs} = Accounts.save_house(other, house_attrs())
      {:ok, view, _html} = live(conn, ~p"/users/settings")

      render_click(view, "delete_house", %{"id" => to_string(theirs.id)})
      render_click(view, "delete_house", %{"id" => "not a number"})
      assert [_house] = Accounts.list_houses(other)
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
      # The email goes in a task.
      assert_receive {:email, %{subject: "Change the email address of your account"}}
      assert Accounts.get_user_by_email(user.email)
    end

    test "a bad address shows the errors", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/users/settings")
      html = view |> element("#email-form") |> render_change(%{user: %{email: "with spaces"}})
      assert html =~ "An email address has one @ and no spaces."

      html =
        view |> form("#email-form", user: %{email: String.upcase(user.email)}) |> render_submit()

      assert html =~ "This is your email address now."

      html = view |> form("#email-form", user: %{email: "bad"}) |> render_submit()
      assert html =~ "An email address has one @ and no spaces."
      assert_no_email_sent()
      assert Accounts.get_user_by_email(user.email)
    end

    test "an address of a different account gets the same answer, and no email", %{conn: conn} do
      other = user_fixture()
      assert_email_sent()
      {:ok, view, _html} = live(conn, ~p"/users/settings")

      html = view |> form("#email-form", user: %{email: other.email}) |> render_submit()
      assert html =~ "We sent a link to the new address."
      refute html =~ "An account has this email address."
      refute_receive {:email, _}, 200
    end

    test "the email is in the language of the page", %{conn: conn} do
      conn = put_req_cookie(conn, "diy_language", "es")
      {:ok, view, _html} = live(conn, ~p"/users/settings")
      view |> form("#email-form", user: %{email: "nuevo@example.com"}) |> render_submit()
      assert_receive {:email, %{subject: "Cambie el correo de su cuenta"}}
    end

    test "an address of an account that nobody confirmed gets the link", %{conn: conn} do
      stranger = unconfirmed_user_fixture()
      {:ok, view, _html} = live(conn, ~p"/users/settings")

      html = view |> form("#email-form", user: %{email: stranger.email}) |> render_submit()
      assert html =~ "We sent a link to the new address."
      assert_receive {:email, %{subject: "Change the email address of your account"}}
    end

    test "a page that stays open after 20 minutes sends no link", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/users/settings")

      # The sign-in of the page is now 30 minutes old.
      :sys.replace_state(view.pid, fn state ->
        old = DateTime.add(DateTime.utc_now(:second), -30, :minute)
        scope = %{state.socket.assigns.current_scope | user: %{user | authenticated_at: old}}
        put_in(state.socket.assigns.current_scope, scope)
      end)

      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               view |> form("#email-form", user: %{email: "new@example.com"}) |> render_submit()

      assert_no_email_sent()
    end

    test "the limit shows a notice, and an error of the email service goes to the log", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, ~p"/users/settings")

      for _ <- 1..5,
          do: view |> form("#email-form", user: %{email: "a@example.com"}) |> render_submit()

      html = view |> form("#email-form", user: %{email: "a@example.com"}) |> render_submit()
      assert html =~ "The app sent too many emails today."

      Application.put_env(:diy, DIY.Mailer, adapter: DIY.Mailer.Cloudflare)
      on_exit(fn -> Application.put_env(:diy, DIY.Mailer, adapter: Swoosh.Adapters.Test) end)

      assert send_change(view, "b@example.com") =~
               "The email of a change of address did not go (:not_configured)"

      # An error with more data tells only its kind: here the status.
      Network.stub("api.example.com", Network.status(502, "secret body"))

      Application.put_env(:diy, DIY.Mailer,
        adapter: DIY.Mailer.Cloudflare,
        url: "https://api.example.com/send",
        token: "t"
      )

      log = send_change(view, "c@example.com")
      assert log =~ "did not go (502)"
      refute log =~ "secret body"

      # A transport error tells its module, a raise its exception, and an
      # exit its kind: never the address.
      Network.stub("api.example.com", Network.down())
      assert send_change(view, "d@example.com") =~ "did not go (Web.TypeError)"

      Application.put_env(:diy, DIY.Mailer, adapter: __MODULE__.Raise)
      log = send_change(view, "e@example.com")
      assert log =~ "did not go (RuntimeError)"
      refute log =~ "e@example.com"

      Application.put_env(:diy, DIY.Mailer, adapter: __MODULE__.Exit)
      assert send_change(view, "f@example.com") =~ "did not go (:exit)"

      Application.put_env(:diy, DIY.Mailer, adapter: __MODULE__.Other)
      log = send_change(view, "g@example.com")
      assert log =~ "did not go (other)"
      refute log =~ "g@example.com"
    end

    test "the answer comes before the email goes", %{conn: conn} do
      Application.put_env(:diy, DIY.Mailer, adapter: __MODULE__.Slow, test: self())
      on_exit(fn -> Application.put_env(:diy, DIY.Mailer, adapter: Swoosh.Adapters.Test) end)
      {:ok, view, _html} = live(conn, ~p"/users/settings")
      html = view |> form("#email-form", user: %{email: "slow@example.com"}) |> render_submit()
      assert html =~ "We sent a link to the new address."

      # The adapter still waits.
      assert_receive {:email, pid}, 5_000
      send(pid, :go)
      wait_for_emails()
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
