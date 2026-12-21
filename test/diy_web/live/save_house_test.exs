defmodule DIYWeb.SaveHouseTest do
  use DIYWeb.ConnCase

  import Phoenix.LiveViewTest
  import DIY.AccountsFixtures

  alias DIY.{Accounts, Build, House, Stubs}
  alias DIY.Accounts.Scope

  @moduletag :db

  setup do
    Stubs.weather()
    Stubs.market()
    :ok
  end

  defp house(size \\ 1800) do
    {house, rooms, items} =
      House.preset(%{size: size, year: 2005, floors: 2, heat: "gas", lot: nil})

    {:ok, build} = Build.choose_door(Build.new(), "my_house")
    {:ok, build} = Build.set_zip(build, "75070")
    Build.put_house(build, house, rooms, items)
  end

  defp sheet(conn, build \\ house()) do
    {:ok, view, _html} = live(conn, ~p"/?sheet=share")
    render_hook(view, "device:restore", %{"text" => Build.to_json(build), "stamp" => build.stamp})
    settle(view)
    view
  end

  test "with no account, the sheet has the link to sign in, and the foot too", %{conn: conn} do
    view = sheet(conn)
    refute has_element?(view, "#share-save")
    assert has_element?(view, "#share-account a[href='/users/log-in']")
    assert has_element?(view, "#account-link[href='/users/log-in']")
    # An event with no account changes nothing.
    render_click(view, "save_house", %{})
    refute has_element?(view, "#share-saved")
  end

  test "Save to my account keeps the DATA of the link in the account", %{conn: conn} do
    user = user_fixture()
    scope = Scope.for_user(user)
    view = conn |> log_in_user(user) |> sheet()
    assert has_element?(view, "#account-link[href='/users/settings']")

    view |> element("#share-save") |> render_click()
    assert has_element?(view, "#share-saved")

    url = view |> element("#share-link") |> render() |> attr("value")
    "http://www.example.com/s/" <> data = url
    assert [%{data: ^data}] = Accounts.list_houses(scope)

    # A new DATA (no ZIP code) has no result yet.
    view |> form("#share-zip", %{"zip" => "false"}) |> render_change()
    refute has_element?(view, "#share-saved")
  end

  test "a link with no rooms on its page saves the house with its rooms", %{conn: conn} do
    user = user_fixture()
    scope = Scope.for_user(user)
    view = conn |> log_in_user(user) |> sheet()

    "http://www.example.com/s/" <> with_rooms =
      view |> element("#share-link") |> render() |> attr("value")

    view |> form("#share-inside", %{"inside" => "false"}) |> render_change()

    "http://www.example.com/s/" <> outside =
      view |> element("#share-link") |> render() |> attr("value")

    assert outside != with_rooms

    view |> element("#share-save") |> render_click()
    assert has_element?(view, "#share-saved")
    assert [%{data: ^with_rooms}] = Accounts.list_houses(scope)
    assert {:ok, _build, %{inside: true}} = DIY.Share.decode(with_rooms)
  end

  test "a full account shows a notice", %{conn: conn} do
    user = user_fixture()
    scope = Scope.for_user(user)
    for n <- 1..20, do: {:ok, _} = Accounts.save_house(scope, house_attrs(months: n))
    view = conn |> log_in_user(user) |> sheet()

    view |> element("#share-save") |> render_click()
    assert render(view) =~ "Your account has 20 saved houses."
  end

  test "a DATA that does not open shows the error", %{conn: conn} do
    user = user_fixture()
    view = conn |> log_in_user(user) |> sheet()

    # The page keeps the share: a bad DATA in it gives the error of the
    # changeset.
    :sys.replace_state(view.pid, fn state ->
      share = %{state.socket.assigns.share | save_data: "1bad"}
      put_in(state.socket.assigns.share, share)
    end)

    render_click(view, "save_house", %{})
    assert render(view) =~ "The app cannot save the house now."
    assert has_element?(view, "#share-save-error")
  end

  defp attr(html, name) do
    [_, value] = Regex.run(~r/#{name}="([^"]*)"/, html)
    value
  end
end
