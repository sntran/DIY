defmodule DIYWeb.HubScreenTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias DIY.{Build, House}
  alias DIYWeb.HubScreen

  # A build with a station in the garage, linked to the hub.
  defp build do
    {house, rooms, items} =
      House.preset(%{size: 1800, year: 2005, floors: 2, heat: "gas", lot: nil})

    {:ok, build} = Build.choose_door(Build.new(), "my_house")
    build = Build.put_house(build, house, rooms, items)
    garage = Enum.find(build.rooms, &(&1.name == "Garage")).id
    {:ok, build, station} = Build.add_item(build, garage, "power_station")
    {:ok, build} = Build.link_unit(build, station, "hub:5037CD3A3B91")
    build
  end

  # The id of the linked station.
  defp station(build), do: Enum.find_value(build.units, fn {id, _unit} -> id end)

  # A device of a scan, as DIYWeb.MakerLink.read_hub/1 gives it.
  defp device(fields) do
    Map.merge(
      %{
        key: "aabbccddee01",
        mac: "aa:bb:cc:dd:ee:01",
        ip: nil,
        host: nil,
        wifi: false,
        signal: nil,
        maker: nil,
        device_key: nil,
        name: nil,
        model: nil,
        linked: false,
        watched: false
      },
      fields
    )
  end

  defp link(fields) do
    Map.merge(
      %{
        state: "connected",
        stations: [%{}],
        command: nil,
        command_id: nil,
        update: nil,
        hub_page: "home",
        hub_device: nil,
        hub: %{version: "0.4.7", watch: [], scan: nil, setup: nil}
      },
      fields
    )
  end

  defp screen(link, build \\ build()),
    do: render_component(&HubScreen.screen/1, link: link, build: build)

  test "the home page: the state, the counts and the keys" do
    html = screen(link(%{}))
    assert html =~ ~s(data-page="home")
    assert html =~ "Home hub 0.4.7"
    assert html =~ "Connected"
    assert html =~ "1 station"
    assert html =~ "0 devices watched."
    assert html =~ ~s(id="hub-screen-scan")
    assert html =~ ~s(id="hub-screen-sign-in-key")
    refute html =~ "disabled"

    watch = [%{kept: [%{}, %{}]}, %{kept: [%{}]}]

    html =
      screen(
        link(%{
          stations: nil,
          update: "pending",
          hub: %{version: nil, watch: watch, scan: nil, setup: nil}
        })
      )

    assert html =~ "0 stations"
    assert html =~ "2 devices watched, 3 odd moments kept."
    assert html =~ ~r/id="hub-screen-update"[^>]*disabled/

    assert screen(link(%{hub: %{watch: [%{kept: [%{}]}]}})) =~
             "1 device watched, 1 odd moment kept."

    assert screen(link(%{hub: nil})) =~ "0 devices watched"

    # A page that the screen does not have: home.
    assert screen(link(%{hub_page: "x"})) =~ ~s(data-page="home")
  end

  test "a hub that is not paired, or not connected, shows home and how to pair" do
    for {state, words} <- [
          {"none", "Not paired"},
          {"refused", "Not paired"},
          {"loading", "Connecting"},
          {"connecting", "Connecting"},
          {"offline", "No news"}
        ] do
      html = screen(link(%{state: state, hub_page: "scan"}))
      assert html =~ ~s(data-page="home"), state
      assert html =~ words, state
      assert html =~ "tap Open DIY", state
      refute html =~ "hub-screen-scan\"", state
    end

    # With no link at all (a page with no makers).
    html = render_component(&HubScreen.screen/1, link: nil, build: build())
    assert html =~ "Not paired"
  end

  test "the scan: no scan yet, a scan, and a scan that runs" do
    html = screen(link(%{hub_page: "scan"}))
    assert html =~ ~s(data-page="scan")
    assert html =~ "No scan yet"
    assert html =~ ~r/id="hub-screen-rescan"[^>]*>\s*Scan\s*</

    devices = [
      device(%{
        key: "5037cd3a3b91",
        maker: "pecron",
        device_key: "5037CD3A3B91",
        name: "Home F5000",
        linked: true,
        wifi: true
      }),
      device(%{key: "b8d08f98c9db", maker: "pecron", device_key: "B8D08F98C9DB", name: "Cabin"}),
      device(%{key: "aabbccddee02", host: "pixel-9", wifi: true}),
      device(%{key: "aabbccddee03", ip: "192.168.8.10"}),
      device(%{key: "aabbccddee04", mac: nil})
    ]

    scan = %{when: "Dec 22, 9:00 AM", devices: devices}
    hub = %{version: "0.4.7", watch: [], scan: scan, setup: nil}
    html = screen(link(%{hub_page: "scan", hub: hub}))
    assert html =~ "On your network: 5"
    assert html =~ "Scan again"

    # The item of the house has its name and its room; the others their
    # name in the account, on the network, their address, or their key.
    assert html =~ ~r/[A-Za-z0-9 ]+ in Garage/
    assert html =~ "Pecron · linked to the hub"
    assert html =~ "Cabin"
    assert html =~ "Pecron · not linked"
    assert html =~ "pixel-9"
    assert html =~ "Maker not known · Wi-Fi"
    assert html =~ "Device 192.168.8.10"
    assert html =~ "aabbccddee04"
    assert html =~ ~r/class="hub-row is-known is-linked"/

    # A station of a unit that went away keeps its name in the account.
    {:ok, other} = Build.unlink_unit(build(), station(build()))
    assert screen(link(%{hub_page: "scan", hub: hub}), other) =~ "Home F5000"

    html = screen(link(%{hub_page: "scan", hub: hub, command: "pending"}))
    assert html =~ "Scanning…"
    assert html =~ ~r/id="hub-screen-rescan"[^>]*disabled/
  end

  test "a device of the scan: link, unlink, sign in, and watch" do
    devices = [
      device(%{
        key: "5037cd3a3b91",
        maker: "pecron",
        device_key: "5037CD3A3B91",
        linked: true,
        watched: true
      }),
      device(%{
        key: "b8d08f98c9db",
        maker: "pecron",
        device_key: "B8D08F98C9DB",
        ip: "192.168.8.50",
        signal: -58
      }),
      device(%{key: "aabbccddee02"})
    ]

    hub = %{version: "0.4.7", watch: [], scan: %{when: nil, devices: devices}, setup: nil}
    page = fn key -> screen(link(%{hub_page: "device", hub_device: key, hub: hub})) end

    html = page.("5037cd3a3b91")
    assert html =~ ~s(data-page="device")
    assert html =~ " in Garage"
    assert html =~ ~s(id="hub-screen-unlink")
    assert html =~ ~s(phx-value-key="5037CD3A3B91")
    refute html =~ "hub-screen-link\""
    refute html =~ "hub-screen-device-sign-in"
    assert html =~ "Stop the watch"
    assert html =~ "maker_hub_unwatch"

    html = page.("b8d08f98c9db")
    assert html =~ ~s(id="hub-screen-link")
    assert html =~ "B8D08F98C9DB"
    assert html =~ "192.168.8.50 · -58 dBm"
    assert html =~ "Sign in to Pecron"
    assert html =~ "Watch it"

    html = page.("aabbccddee02")
    refute html =~ "hub-screen-link\""
    assert html =~ "hub-screen-device-sign-in"

    # A device that the scan does not have now: the scan.
    assert page.("ffffffffffff") =~ ~s(data-page="scan")

    # While a command waits, the keys wait.
    html =
      screen(link(%{hub_page: "device", hub_device: "b8d08f98c9db", hub: hub, command: "sent"}))

    assert html =~ ~r/id="hub-screen-link"[^>]*disabled/
  end

  test "the sign-in: the form, and the words of its end" do
    sign_in = fn link -> screen(link(Map.put(link, :hub_page, "sign_in"))) end
    html = sign_in.(%{})
    assert html =~ ~s(data-page="sign_in")
    assert html =~ ~s(autocomplete="username")
    assert html =~ ~s(autocomplete="current-password")
    assert html =~ "maker:hub_sign_in"
    assert html =~ "your browser can keep it"

    assert sign_in.(%{command: "pending"}) =~ "The hub signs in…"

    setup = fn fields ->
      %{
        version: nil,
        watch: [],
        scan: nil,
        setup: Map.merge(%{cmd: "sign_in", devices: []}, fields)
      }
    end

    assert sign_in.(%{hub: setup.(%{state: "failed", error: "Wrong password."})}) =~
             "Wrong password."

    assert sign_in.(%{hub: setup.(%{state: "failed", error: nil})}) =~ "The sign-in failed."

    assert sign_in.(%{hub: setup.(%{state: "done", devices: [%{}, %{}]})}) =~
             "Signed in: 2 stations. Scan again to find them."

    assert sign_in.(%{hub: setup.(%{state: "working", cmd: "scan"})}) =~
             "your browser can keep it"
  end
end
