defmodule DIYWeb.StationScreenTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias DIYWeb.StationScreen

  # A station of a hub that tells nothing yet.
  defp station(fields) do
    Map.merge(
      %{
        battery: nil,
        input: nil,
        output: nil,
        details: [],
        switches: [],
        online: true,
        reachable: true,
        known: false,
        last_numbers: false,
        screen: nil,
        rules: nil,
        name: nil,
        device: "5037CD3A3B91",
        charge: nil,
        io: nil
      },
      fields
    )
  end

  defp screen(fields, kwh \\ nil),
    do: render_component(&StationScreen.screen/1, station: station(fields), item: "i1", kwh: kwh)

  test "a station that tells no numbers yet: the first home screen" do
    html = screen(%{})
    assert html =~ ~s(data-page="home")
    assert html =~ "No numbers yet"
    refute html =~ "screen-pill"
    assert html =~ ~s(id="screen-battery")
    assert html =~ ~s(stroke-dasharray="0 100")
    assert html =~ ~r/id="screen-time"[^>]*>\s*<\/span>/
    # A page that the screen does not have: the home screen.
    assert screen(%{screen: "x"}) =~ ~s(data-page="home")
  end

  test "the last numbers, and the time until the battery is empty" do
    html =
      screen(
        %{known: true, last_numbers: true, online: false, battery: 100, input: 0, output: 500},
        5.12
      )

    assert html =~ "Last numbers"
    assert html =~ "100%"
    assert html =~ ~s(stroke-dasharray="100 100")
    assert html =~ "About 10 h 10 min left"
  end

  test "the Control Center of a station with no switch, and the page of the hub" do
    assert screen(%{screen: "control"}) =~ ~s(id="screen-no-switch")
    # The station has no name: the page tells its key.
    html = screen(%{screen: "hub", online: false})
    assert html =~ "5037CD3A3B91"
    assert html =~ "Not connected"
    # The Menu with no rules: no key Automation. The page Automation with
    # no rules is the Menu.
    refute screen(%{screen: "menu"}) =~ "screen-menu-automation"
    assert screen(%{screen: "automation"}) =~ ~s(data-page="menu")
    # The page Input and Output Settings, with no speed of the AC charge.
    html = screen(%{screen: "io"})
    assert html =~ ~s(id="hub-io")
    assert html =~ ~s(id="hub-io-back")
  end

  test "a station with no link: the stations of the hub, or how to get a hub" do
    choice = %{unit: "hub:5037CD3A3B91", name: "Home F5000", maker: "hub"}

    html =
      render_component(&StationScreen.screen/1, station: nil, choices: [choice], item: "i1")

    assert html =~ ~s(data-page="unlinked")
    assert html =~ ~s(id="screen-link-0")
    assert html =~ ~s(phx-value-unit="hub:5037CD3A3B91")
    assert html =~ "Link to Home F5000"
    refute html =~ "screen-no-hub"

    html = render_component(&StationScreen.screen/1, station: nil, item: "i1")
    assert html =~ ~s(id="screen-no-hub")
    refute html =~ "screen-link-0"
  end
end
