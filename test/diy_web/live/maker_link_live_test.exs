defmodule DIYWeb.MakerLinkLiveTest do
  @moduledoc "The direct link to the cloud of Pecron, with no Home Assistant (`DIYWeb.MakerLink`)."
  use DIYWeb.ConnCase, async: true
  use ExUnitProperties

  import Phoenix.LiveViewTest

  alias DIY.{Build, House, Stubs}
  alias DIYWeb.MakerLink

  setup do
    Stubs.weather()
    Stubs.market()
    :ok
  end

  defp preset do
    {house, rooms, items} =
      House.preset(%{size: 1800, year: 2005, floors: 2, heat: "gas", lot: nil})

    {:ok, build} = Build.choose_door(Build.new(), "my_house")
    {:ok, build} = Build.set_zip(build, "75070")
    Build.put_house(build, house, rooms, items)
  end

  defp open(conn, path, build) do
    {:ok, view, _html} = live(conn, path)
    render_hook(view, "device:restore", %{"text" => Build.to_json(build), "stamp" => build.stamp})
    view
  end

  defp build_of(view), do: :sys.get_state(view.pid).socket.assigns.build

  defp status(view, state, error \\ nil),
    do:
      render_hook(view, "maker:status", %{"maker" => "pecron", "state" => state, "error" => error})

  defp stations(view, stations),
    do: render_hook(view, "maker:stations", %{"maker" => "pecron", "stations" => stations})

  # Two stations of the account: an E3800LFP in the garage, and a station
  # at a cabin that Pecron cannot reach now.
  defp e3800(fields \\ %{}) do
    Map.merge(
      %{
        "id" => "dev_1",
        "name" => "Garage battery",
        "model" => "E3800LFP",
        "online" => true,
        "battery" => 82,
        "input" => 640,
        "output" => 1250,
        "ac" => "on",
        "dc" => "off"
      },
      fields
    )
  end

  @cabin %{
    "id" => "dev_2",
    "name" => "Cabin",
    "model" => "X9",
    "online" => false,
    "battery" => 40,
    "input" => nil,
    "output" => nil,
    "ac" => "off",
    "dc" => nil
  }

  # A DELTA Pro 3 of the account of EcoFlow.
  defp dp3(fields \\ %{}) do
    Map.merge(
      %{
        "id" => "DP3A",
        "name" => "Garage EcoFlow",
        "model" => "Delta Pro 3",
        "online" => true,
        "battery" => 57,
        "input" => 0,
        "output" => 2310,
        "ac" => "on",
        "dc" => "off"
      },
      fields
    )
  end

  defp ecoflow(view, state, error \\ nil, region \\ nil),
    do:
      render_hook(view, "maker:status", %{
        "maker" => "ecoflow",
        "state" => state,
        "error" => error,
        "region" => region
      })

  defp ecoflow_stations(view, stations),
    do: render_hook(view, "maker:stations", %{"maker" => "ecoflow", "stations" => stations})

  # The page Rooms with a power station in the garage, its panel open.
  defp station_page(conn) do
    build = preset()
    garage = Enum.find(build.rooms, &(&1.name == "Garage")).id
    {:ok, build, id} = Build.add_item(build, garage, "power_station")
    view = open(conn, ~p"/inside?#{[item: id]}", build)
    {view, id}
  end

  test "the card in Settings: the token goes to the hook, not to the LiveView", %{conn: conn} do
    view = open(conn, ~p"/settings", preset())

    # Before the hook tells the state, the card waits.
    assert has_element?(view, "#pecron-card h2", "Pecron")
    refute has_element?(view, "#pecron-form")

    status(view, "none")
    assert has_element?(view, "#pecron-status[role=status]", "Not connected.")

    assert has_element?(
             view,
             ~s(#pecron-form[data-maker=pecron] input[name=token][type=password][autocomplete=off])
           )

    form = view |> element("#pecron-form") |> render()
    assert form =~ "maker:connect"
    refute form =~ ~s(phx-submit="maker)
    refute has_element?(view, "#pecron-disconnect")

    # A token that is not a token of Pecron.
    status(view, "none", "format")
    assert has_element?(view, "#pecron-error[role=alert]", "A token of Pecron starts with phk_.")

    status(view, "connecting")
    assert has_element?(view, "#pecron-status", "The app connects to Pecron.")
    refute has_element?(view, "#pecron-form")
    refute has_element?(view, "#pecron-error")

    status(view, "connected")
    stations(view, [e3800(), @cabin])
    assert has_element?(view, "#pecron-status", "Connected to Pecron: 2 stations.")

    status(view, "offline", "unreachable")
    assert has_element?(view, "#pecron-status", "The app cannot reach Pecron now.")
    assert has_element?(view, "#pecron-error", "Pecron does not answer now.")
    refute has_element?(view, "#pecron-form")

    status(view, "refused", "token")
    assert has_element?(view, "#pecron-status", "Pecron does not accept the token.")
    assert has_element?(view, "#pecron-form")

    view |> element("#pecron-disconnect") |> render_click()
    assert_push_event(view, "maker:disconnect", %{maker: "pecron"})
    render_click(view, "maker_disconnect", %{"maker" => "other"})
    refute_push_event(view, "maker:disconnect", _payload)
  end

  test "a station links to a station of the account, and shows its numbers", %{conn: conn} do
    {view, id} = station_page(conn)

    # With no link to Pecron, the panel has no part Pecron.
    refute has_element?(view, "#part-maker")
    status(view, "connected")
    stations(view, [e3800(), @cabin])

    # The stations of the account, to link.
    assert has_element?(view, "#part-maker-title", "Pecron")
    assert has_element?(view, "#maker-choice-0", "Garage battery (E3800LFP)")
    assert has_element?(view, "#maker-choice-1", "Cabin (X9)")

    # A unit that the page does not offer changes nothing.
    render_click(view, "maker_link", %{"item" => id, "unit" => "pecron:dev_9"})
    assert build_of(view).units == %{}

    # The link: the station gets the model of the E3800LFP.
    view |> element("#maker-choice-0") |> render_click()
    assert build_of(view).units == %{id => "pecron:dev_1"}
    {:ok, station} = Build.item(build_of(view), id)
    assert station.params["model"] == "pecron_e3800lfp"
    assert has_element?(view, "#item-stage-title", "Pecron E3800LFP")
    refute has_element?(view, "#maker-choices")

    # The numbers and the switches.
    assert has_element?(view, "#pecron-battery", "82%")
    assert has_element?(view, "#pecron-input", "640 W")
    assert has_element?(view, "#pecron-output", "1,250 W")

    assert has_element?(
             view,
             "#pecron-switch-ac[role=switch][aria-checked=true][aria-disabled=false]"
           )

    assert has_element?(view, "#pecron-ac-state[role=status]", "It is on.")
    assert has_element?(view, "#pecron-dc-state", "It is off.")

    # The other station is not a choice now: a second station links to it.
    garage = Enum.find(build_of(view).rooms, &(&1.name == "Garage")).id
    {:ok, build, other} = Build.add_item(build_of(view), garage, "power_station")
    {:ok, build} = Build.update_item(build, other, %{"model" => "anker_solix_f3800"})
    view = open(conn, ~p"/inside?#{[item: other]}", build)
    status(view, "connected")
    stations(view, [e3800(), @cabin])
    assert has_element?(view, "#maker-choice-0", "Cabin (X9)")
    refute has_element?(view, "#maker-choice-1")
    # A long name wraps. After a choice, the title of the part takes the
    # focus: the key goes away.
    assert has_element?(view, "#maker-choice-0.stage-btn-wrap")
    assert has_element?(view, "#part-maker-title[tabindex='-1']")
    choice = view |> element("#maker-choice-0") |> render()
    assert choice =~ "maker_link" and choice =~ "#part-maker-title"

    # A model that the person chose stays.
    view |> element("#maker-choice-0") |> render_click()
    {:ok, station} = Build.item(build_of(view), other)
    assert station.params["model"] == "anker_solix_f3800"

    # Pecron cannot reach this station: its last numbers, and no switch.
    assert has_element?(view, "#maker-unreachable", "Pecron cannot reach the station now.")
    assert has_element?(view, "#pecron-battery", "40%")
    assert has_element?(view, "#pecron-ac-state", "Pecron cannot reach the station now.")
    assert has_element?(view, "#pecron-dc-state", "Pecron has no switch for it.")
    assert has_element?(view, "#pecron-switch-ac[aria-disabled=true]")
    view |> element("#pecron-switch-ac") |> render_click()
    refute_push_event(view, "maker:control", _payload)

    # With no link, the part does not tell the state of the station now:
    # one note tells the last numbers.
    status(view, "offline", "offline")
    assert has_element?(view, "#maker-offline", "These are its last numbers.")
    refute has_element?(view, "#maker-unreachable")
    status(view, "connected")
    assert has_element?(view, "#maker-unreachable")

    # The rows of the switches are in one element that stays. The part
    # tells which station of the account it is.
    assert has_element?(view, "#maker-station #pecron-switches #pecron-ac")
    assert has_element?(view, "#maker-name", "This is Cabin in your account of Pecron.")

    # The end of the link: the choices again. The title takes the focus.
    assert view |> element("#maker-unlink") |> render() =~ "#part-maker-title"
    view |> element("#maker-unlink") |> render_click()
    refute_push_event(view, "diy:focus", _payload)
    assert build_of(view).units == %{id => "pecron:dev_1"}
    assert has_element?(view, "#maker-choice-0", "Cabin (X9)")
    render_click(view, "maker_unlink", %{"item" => other})
    assert build_of(view).units == %{id => "pecron:dev_1"}
  end

  test "a switch turns the outlets on and off, and tells the end", %{conn: conn} do
    {view, id} = station_page(conn)
    status(view, "connected")
    stations(view, [e3800()])
    view |> element("#maker-choice-0") |> render_click()

    view |> element("#pecron-switch-ac") |> render_click()

    assert_push_event(view, "maker:control", %{
      maker: "pecron",
      device: "dev_1",
      part: "ac",
      on: false
    })

    assert has_element?(view, "#pecron-switch-ac[aria-disabled=true]")
    assert has_element?(view, "#pecron-ac-state", "Pecron turns it off.")

    # While the control waits, a second tap changes nothing, and new
    # numbers do not end it. The end of a different part, or of a
    # different device, does not end it.
    view |> element("#pecron-switch-ac") |> render_click()
    refute_push_event(view, "maker:control", _payload)
    stations(view, [e3800(%{"battery" => 81})])
    assert has_element?(view, "#pecron-ac-state", "Pecron turns it off.")

    done = fn device, part, error ->
      render_hook(view, "maker:control_done", %{
        "maker" => "pecron",
        "device" => device,
        "part" => part,
        "error" => error
      })
    end

    done.("dev_1", "dc", nil)
    done.("dev_2", "ac", nil)
    done.("dev_1", "ac", "bad error")
    assert has_element?(view, "#pecron-ac-state", "Pecron turns it off.")

    # The end, then the poll gives the new state.
    done.("dev_1", "ac", nil)
    stations(view, [e3800(%{"ac" => "off"})])
    assert has_element?(view, "#pecron-ac-state", "It is off.")
    assert has_element?(view, "#pecron-switch-ac[aria-checked=false]")

    # Pecron refuses: the error stays until a new state of the part.
    render_click(view, "maker_switch", %{"item" => id, "part" => "dc", "on" => "true"})
    assert_push_event(view, "maker:control", %{part: "dc", on: true})
    assert has_element?(view, "#pecron-dc-state", "Pecron turns it on.")
    done.("dev_1", "dc", "failed")
    assert has_element?(view, "#pecron-dc-state", "Pecron did not do it. Try again. It is off.")
    stations(view, [e3800(%{"ac" => "off", "battery" => 81})])
    assert has_element?(view, "#pecron-dc-state", "Pecron did not do it.")
    stations(view, [e3800(%{"ac" => "off", "dc" => "on"})])
    assert has_element?(view, "#pecron-dc-state", "It is on.")
    refute has_element?(view, "#pecron-dc-state", "Try again")

    # A tap with no unit, a part that is not a switch, or a value that is
    # not true or false: nothing.
    render_click(view, "maker_switch", %{"item" => "x", "part" => "ac", "on" => "true"})
    render_click(view, "maker_switch", %{"item" => id, "part" => "battery", "on" => "true"})
    render_click(view, "maker_switch", %{"item" => id, "part" => "ac", "on" => "yes"})
    refute_push_event(view, "maker:control", _payload)

    # A control that waits stays when a poll fails: its end comes from the
    # hook, with its error. With the link not connected, a switch does not
    # work, and the panel keeps the last numbers.
    render_click(view, "maker_switch", %{"item" => id, "part" => "ac", "on" => "true"})
    assert_push_event(view, "maker:control", %{part: "ac"})
    status(view, "offline", "offline")

    assert %{{"pecron", "dev_1", "ac"} => {:pending, true}} =
             :sys.get_state(view.pid).socket.assigns.maker_control

    # With no link, the switch tells it, also while its control waits.
    assert has_element?(view, "#pecron-ac-state", "The app has no link to Pecron now.")

    render_hook(view, "maker:control_done", %{
      "maker" => "pecron",
      "device" => "dev_1",
      "part" => "ac",
      "error" => "offline"
    })

    assert has_element?(view, "#maker-notes #maker-offline", "The app cannot reach Pecron now.")
    assert has_element?(view, "#maker-offline", "These are its last numbers.")
    refute has_element?(view, "#maker-closed")
    assert has_element?(view, "#pecron-switch-ac[aria-disabled=true]")
    assert has_element?(view, "#pecron-ac-state", "The app has no link to Pecron now.")
    render_click(view, "maker_switch", %{"item" => id, "part" => "dc", "on" => "false"})
    refute_push_event(view, "maker:control", _payload)
    assert has_element?(view, "#pecron-battery", "82%")

    # A disconnect ends the controls that wait.
    status(view, "connected")
    render_click(view, "maker_switch", %{"item" => id, "part" => "dc", "on" => "false"})
    assert_push_event(view, "maker:control", %{part: "dc"})
    status(view, "none")
    assert :sys.get_state(view.pid).socket.assigns.maker_control == %{}
    assert has_element?(view, "#maker-closed", "The app has no link to Pecron now.")
  end

  test "a part that the station does not have has no switch, also while the page waits for a list",
       %{conn: conn} do
    {view, id} = station_page(conn)
    status(view, "connected")
    stations(view, [e3800(%{"dc" => nil})])
    view |> element("#maker-choice-0") |> render_click()
    assert has_element?(view, "#pecron-switch-ac[aria-disabled=false]")
    refute has_element?(view, "#pecron-switch-dc")
    assert has_element?(view, "span#pecron-dc-label", "DC outlets")

    # A new token, an error and a disconnect: the switches of the last
    # list stay. The DC outlets get no switch, and the AC switch stays.
    for {state, list} <- [
          {"connecting", nil},
          {"offline", nil},
          {"connected", [e3800(%{"dc" => nil})]},
          {"none", nil}
        ] do
      stations(view, list)
      status(view, state)
      assert has_element?(view, "#pecron-switch-ac")
      refute has_element?(view, "#pecron-switch-dc")
      assert has_element?(view, "#pecron-dc-state", "Pecron has no switch for it.")
    end

    assert has_element?(view, "#pecron-ac-state", "The app has no link to Pecron now.")

    # A new page: before the first list, the station has no switches. The
    # page does not know them. They come with the list. Before the hook
    # tells the state, the page waits for it as for a connect.
    view = open(conn, ~p"/inside?#{[item: id]}", build_of(view))
    assert has_element?(view, "#maker-connecting", "The app connects to Pecron.")
    refute has_element?(view, "#maker-name")
    status(view, "connecting")
    assert has_element?(view, "#maker-connecting")
    refute has_element?(view, "#pecron-ac")
    refute has_element?(view, "#pecron-dc")
    status(view, "connected")
    stations(view, [e3800(%{"dc" => nil})])
    assert has_element?(view, "#pecron-switch-ac[aria-checked=true]")
    assert has_element?(view, "#pecron-dc-state", "Pecron has no switch for it.")
  end

  test "a station that the account does not have now, and a link that closes", %{conn: conn} do
    {view, id} = station_page(conn)
    status(view, "connected")
    stations(view, [e3800()])
    view |> element("#maker-choice-0") |> render_click()

    stations(view, [@cabin])

    assert has_element?(
             view,
             "#maker-gone",
             "Your account of Pecron does not have this station now."
           )

    refute has_element?(view, "#pecron-switch-ac")
    refute has_element?(view, "#pecron-station-wait")
    assert has_element?(view, "#maker-unlink")
    # The element of the parts stays, so the key below it keeps the focus.
    assert has_element?(view, "#part-maker #maker-station")

    # The page waits for the stations of a new token. The last list did
    # not have the station, so the page does not know its switches.
    stations(view, nil)

    assert has_element?(
             view,
             "#pecron-station-wait",
             "The app waits for the numbers of the station."
           )

    refute has_element?(view, "#pecron-ac-state")

    # A disconnect: the panel tells it, and the link of the build stays.
    status(view, "none")
    assert has_element?(view, "#maker-closed")
    assert build_of(view).units == %{id => "pecron:dev_1"}

    # With no link, the end of the link has no choices: the part goes. The
    # title of the panel takes the focus after the patch.
    view |> element("#maker-unlink") |> render_click()
    assert_push_event(view, "diy:focus", %{to: "#item-stage-title"})
    refute has_element?(view, "#part-maker")
    {:ok, build} = Build.link_unit(build_of(view), id, "pecron:dev_1")
    view = open(conn, ~p"/inside?#{[item: id]}", build)

    # A new token that Pecron refuses: the last numbers stay, and the note
    # tells it.
    status(view, "connected")
    stations(view, [e3800()])
    status(view, "refused", "token")
    assert has_element?(view, "#maker-closed", "These are its last numbers.")
    assert has_element?(view, "#pecron-battery", "82%")
  end

  test "a payload that the page cannot read changes nothing", %{conn: conn} do
    {view, _id} = station_page(conn)
    status(view, "connected")
    stations(view, [e3800()])
    view |> element("#maker-choice-0") |> render_click()
    before = :sys.get_state(view.pid).socket.assigns.makers

    for bad <- [
          [e3800(), e3800(%{"id" => "a/b"})],
          List.duplicate(e3800(), 101),
          "stations"
        ] do
      stations(view, bad)
      assert :sys.get_state(view.pid).socket.assigns.makers == before
    end

    # A number that the page cannot read is not known. The other numbers
    # stay.
    for {part, value} <- [
          {"battery", 101},
          {"battery", "82"},
          {"output", 1_000_001},
          {"input", -5}
        ] do
      stations(view, [e3800(%{part => value})])
      assert has_element?(view, "#pecron-#{part}", "Not known")
      assert has_element?(view, "#pecron-ac-state", "It is on.")
    end

    stations(view, [e3800(%{"battery" => 100, "output" => 1_000_000})])
    assert has_element?(view, "#pecron-battery", "100%")
    assert has_element?(view, "#pecron-output", "1,000,000 W")
    stations(view, [e3800()])

    render_hook(view, "maker:stations", %{"maker" => "other", "stations" => []})
    render_hook(view, "maker:stations", %{"stations" => []})
    render_hook(view, "maker:status", %{"maker" => "pecron", "state" => "lost"})
    render_hook(view, "maker:status", %{"maker" => "other", "state" => "none"})
    render_hook(view, "maker:control_done", %{"maker" => "other"})
    render_hook(view, "maker:control_done", %{})
    assert :sys.get_state(view.pid).socket.assigns.makers == before

    # A station with an id that is not an id, or that is not a station.
    # Texts that are too long, and a switch with a state that the page does
    # not know, are nil.
    assert MakerLink.read_stations([e3800(), e3800(%{"id" => "a/b"})]) == :error
    assert MakerLink.read_stations([e3800(), "station"]) == :error

    [station] =
      MakerLink.read_stations([
        e3800(%{"name" => String.duplicate("x", 201), "model" => 5, "ac" => "maybe"})
      ])

    assert %{"name" => nil, "model" => nil, "ac" => nil, "dc" => "off"} = station
    assert MakerLink.status(%{state: "loading"}, "pecron") == nil
    assert MakerLink.message("storage", "pecron") =~ "cannot keep the token"
    assert MakerLink.message("token", "pecron") == "Pecron does not accept the token."

    assert MakerLink.message("timeout", "pecron") ==
             "The app got no answer in 20 seconds. Look at the network, and try again later."

    assert MakerLink.message("offline", "pecron") =~ "Look at the network"
    assert MakerLink.message("station", "pecron") == "Pecron cannot reach the station now."

    # A page with no links has no choices.
    assert DIYWeb.Inside.unit_choices(%{makers: %{}}, "x") == []
  end

  test "the states of the link in the panel and in the card, and the controls that the page refuses",
       %{conn: conn} do
    {view, _id} = station_page(conn)

    # While the link loads or connects: no choice, and no text of a link
    # that is not there.
    status(view, "connecting")
    stations(view, [e3800()])
    refute has_element?(view, "#maker-choices")
    status(view, "connected")
    view |> element("#maker-choice-0") |> render_click()
    status(view, "connecting")
    assert has_element?(view, "#maker-notes #maker-connecting", "The app connects to Pecron.")
    refute has_element?(view, "#maker-closed")

    # The page does not say "gone" while the link is not connected.
    status(view, "offline", "unreachable")
    stations(view, [@cabin])
    refute has_element?(view, "#maker-gone")
    assert has_element?(view, "#maker-offline", "The app cannot reach Pecron now.")
    refute has_element?(view, "#maker-offline", "last numbers")
    status(view, "connected")
    assert has_element?(view, "#maker-gone")

    # An error that the page does not know is no error.
    status(view, "offline", "<b>other</b>")
    assert :sys.get_state(view.pid).socket.assigns.makers["pecron"].error == nil

    # The end of a control that does not wait changes nothing.
    status(view, "connected")
    stations(view, [e3800()])

    render_hook(view, "maker:control_done", %{
      "maker" => "pecron",
      "device" => "dev_1",
      "part" => "ac",
      "error" => "failed"
    })

    assert :sys.get_state(view.pid).socket.assigns.maker_control == %{}

    # A control that Pecron refuses for the token: its own text.
    view |> element("#pecron-switch-ac") |> render_click()

    render_hook(view, "maker:control_done", %{
      "maker" => "pecron",
      "device" => "dev_1",
      "part" => "ac",
      "error" => "denied"
    })

    assert has_element?(
             view,
             "#pecron-ac-state",
             "Pecron did not let the app turn the outlets on or off."
           )
  end

  test "a model that the person chose stays when the station links", %{conn: conn} do
    {view, id} = station_page(conn)
    render_change(view, "item", %{"item_id" => id, "item" => %{"model" => "anker_solix_f3800"}})
    status(view, "connected")
    stations(view, [e3800()])
    view |> element("#maker-choice-0") |> render_click()
    {:ok, station} = Build.item(build_of(view), id)
    assert station.params["model"] == "anker_solix_f3800"
  end

  test "an item of a device of Home Assistant has no choice of a maker", %{conn: conn} do
    build = preset()
    garage = Enum.find(build.rooms, &(&1.name == "Garage")).id
    {:ok, build, id} = Build.add_device(build, garage, "power_station", "ha_1")
    view = open(conn, ~p"/inside?#{[item: id]}", build)
    status(view, "connected")
    stations(view, [e3800()])
    refute has_element?(view, "#maker-choices")
    refute has_element?(view, "#part-maker")

    # An event of the page with a unit for this item changes nothing.
    render_click(view, "maker_link", %{"item" => id, "unit" => "pecron:dev_1"})
    assert build_of(view).units == %{}
  end

  test "a new token ends the controls that wait", %{conn: conn} do
    {view, _id} = station_page(conn)
    status(view, "connected")
    stations(view, [e3800()])
    view |> element("#maker-choice-0") |> render_click()
    view |> element("#pecron-switch-ac") |> render_click()
    assert :sys.get_state(view.pid).socket.assigns.maker_control != %{}
    status(view, "connecting")
    assert :sys.get_state(view.pid).socket.assigns.maker_control == %{}
  end

  test "the status of the card takes the focus after Connect and Disconnect", %{conn: conn} do
    view = open(conn, ~p"/settings", preset())
    status(view, "none")
    assert has_element?(view, "#pecron-status[tabindex='-1']")
    assert view |> element("#pecron-form") |> render() =~ "#pecron-status"
    status(view, "connected")
    assert view |> element("#pecron-disconnect") |> render() =~ "#pecron-status"
    view |> element("#pecron-disconnect") |> render_click()
    assert_push_event(view, "maker:disconnect", %{maker: "pecron"})
  end

  test "the card tells the access of the token, and a refused token one time", %{conn: conn} do
    view = open(conn, ~p"/settings", preset())
    status(view, "none")
    assert has_element?(view, "#pecron-card", "The token has the same access as your account")
    assert has_element?(view, "#pecron-card", "Allow HA to send control commands")
    status(view, "refused", "token")
    assert has_element?(view, "#pecron-status", "Pecron does not accept the token.")
    refute has_element?(view, "#pecron-error")
    status(view, "refused", "format")
    assert has_element?(view, "#pecron-error", "starts with phk_")
  end

  test "a station in a van links too", %{conn: conn} do
    build = preset()
    driveway = Enum.find(build.rooms, &(&1.name == "Driveway")).id
    {:ok, build, van} = Build.add_item(build, driveway, "camper_van")
    places = DIY.Catalog.kind("power_station").places
    zone = build |> Build.zones(van) |> Enum.find(&(&1.place in places))
    {:ok, build, id} = Build.add_item(build, zone.id, "power_station")
    view = open(conn, ~p"/van?#{[id: van, item: id]}", build)
    status(view, "connected")
    stations(view, [e3800()])
    view |> element("#maker-choice-0") |> render_click()
    assert build_of(view).units == %{id => "pecron:dev_1"}
    assert has_element?(view, "#pecron-battery", "82%")
  end

  test "an empty name is no name: the choice tells the maker", %{conn: conn} do
    for name <- ["", "  "] do
      assert [%{"name" => nil}] = MakerLink.read_stations([e3800(%{"name" => name})])
    end

    {view, _id} = station_page(conn)
    status(view, "connected")
    stations(view, [e3800(%{"name" => ""})])
    assert has_element?(view, "#maker-choice-0", "Pecron (E3800LFP)")
  end

  defp hub(view, state, error \\ nil),
    do: render_hook(view, "maker:status", %{"maker" => "hub", "state" => state, "error" => error})

  defp hub_state(view, hub),
    do: render_hook(view, "maker:hub", %{"maker" => "hub", "hub" => hub})

  defp hub_stations(view, stations),
    do: render_hook(view, "maker:stations", %{"maker" => "hub", "stations" => stations})

  # A station that a home hub reads on the home network: the same parts as
  # Pecron, no switches, and more parts that the app does not read yet.
  defp f5000(fields \\ %{}) do
    Map.merge(
      %{
        "id" => "5037CD3A3B91",
        "name" => "Home F5000",
        "model" => "F5000LFP",
        "online" => true,
        "battery" => 44,
        "input" => 401,
        "output" => 354,
        "solar" => 401
      },
      fields
    )
  end

  test "a home hub: the card takes a pairing code, and gives the hub its devices", %{
    conn: conn
  } do
    view = open(conn, ~p"/settings", preset())
    assert has_element?(view, "#hub-card h2", "Home hub")
    hub(view, "none")
    assert has_element?(view, "#hub-status", "Not connected.")

    assert has_element?(
             view,
             ~s(#hub-form[data-maker=hub] input[name=token][type=password][placeholder="dh1_…"])
           )

    hub(view, "none", "format")
    assert has_element?(view, "#hub-error", "A pairing code of a home hub starts with dh1_.")
    hub(view, "none", "storage")
    assert has_element?(view, "#hub-error", "This browser cannot keep the pairing code.")
    hub(view, "offline", "unreachable")
    assert has_element?(view, "#hub-status", "The app has no new state of the home hub now.")
    assert has_element?(view, "#hub-error", "The home hub sent no state yet.")
    hub(view, "offline", "crypto")
    assert has_element?(view, "#hub-error", "This browser cannot open the state of the home hub.")
    hub(view, "refused", "token")

    assert has_element?(
             view,
             "#hub-status",
             "The pairing code does not open the state of the hub."
           )

    assert has_element?(view, "#hub-form")
    refute has_element?(view, "#hub-update")

    # The key "Update the hub" asks the hook, one ask at a time.
    hub(view, "connected")
    view |> element("#hub-update") |> render_click()
    assert_push_event(view, "maker:update", %{maker: "hub"})
    assert has_element?(view, "#hub-update[disabled]")
    assert has_element?(view, "#hub-update-status", "The app asks the hub to update.")
    render_click(view, "maker_update", %{"maker" => "hub"})
    render_click(view, "maker_update", %{"maker" => "pecron"})
    render_hook(view, "maker:update_done", %{"maker" => "hub"})
    assert has_element?(view, "#hub-update-status", "The hub looks for a new version")
    refute has_element?(view, "#hub-update[disabled]")
    # An end with no ask that waits changes nothing.
    render_hook(view, "maker:update_done", %{"maker" => "hub", "error" => "token"})
    assert has_element?(view, "#hub-update-status", "The hub looks for a new version")
    render_hook(view, "maker:update_done", %{"maker" => "pecron"})
    view |> element("#hub-update") |> render_click()
    render_hook(view, "maker:update_done", %{"maker" => "hub", "error" => "token"})
    assert has_element?(view, "#hub-update-status", "Home hub does not accept the pairing code.")
    view |> element("#hub-update") |> render_click()
    render_hook(view, "maker:update_done", %{"maker" => "hub", "error" => "other"})
    assert has_element?(view, "#hub-update-status", "Home hub did not do it. Try again.")
    # A disconnect ends the ask.
    hub(view, "none")
    hub(view, "connected")
    refute has_element?(view, "#hub-update-status")

    # The app gives the hub its devices: the sign-in form goes to the hook,
    # with the password, not to the LiveView.
    assert has_element?(view, ~s(#hub-sign-in[phx-submit*="maker:hub_sign_in"]))
    assert has_element?(view, "#hub-sign-in input[name=maker][value=pecron]")
    assert has_element?(view, "#hub-sign-in input[name=password][type=password]")
    assert has_element?(view, "#hub-sign-in select[name=region] option[value=eu]", "Europe")
    refute has_element?(view, "#hub-link")

    hub_state(view, %{
      "version" => "0.3.0",
      "setup" => %{"cmd" => "sign_in", "state" => "working"}
    })

    assert has_element?(view, "#hub-version", "The hub runs version 0.3.0.")
    assert has_element?(view, "#hub-setup", "The hub signs in to your account.")

    hub_state(view, %{
      "setup" => %{
        "cmd" => "sign_in",
        "state" => "done",
        "devices" => [
          %{"key" => "5037CD3A3B91", "name" => "Home F5000", "model" => "F5000LFP", "ok" => true},
          %{
            "key" => "AABBCCDDEE01",
            "name" => "",
            "model" => "E3600",
            "ok" => true,
            "linked" => true
          },
          %{"key" => "AABBCCDDEE02", "name" => "E3600_BE48", "ok" => false, "note" => "no key"},
          %{"key" => "AABBCCDDEE03", "ok" => false},
          %{"key" => "bad key!", "ok" => true},
          "x"
        ]
      }
    })

    refute has_element?(view, "#hub-version")
    assert has_element?(view, "#hub-setup", "Select the ones to link")
    assert has_element?(view, "#hub-link input[value='5037CD3A3B91']:not([disabled])")
    assert has_element?(view, "#hub-link input[value='AABBCCDDEE01'][disabled][checked]")
    assert has_element?(view, "#hub-link", "AABBCCDDEE01 (E3600): linked to the hub")
    assert has_element?(view, "#hub-link", "E3600_BE48 (unknown model): no key")

    assert has_element?(
             view,
             "#hub-link",
             "AABBCCDDEE03 (unknown model): the hub has no key of it"
           )

    refute has_element?(view, "#hub-link input[value='bad key!']")

    # Link: the hook seals the command with the device keys.
    assert has_element?(view, "#hub-link[phx-submit=maker_hub_link]")
    render_submit(view, "maker_hub_link", %{"keys" => ["5037CD3A3B91", "bad key!"]})
    assert_push_event(view, "maker:hub_command", %{cmd: "link", keys: ["5037CD3A3B91"]})
    assert has_element?(view, "#hub-command", "The app sends it to the hub.")
    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "link"})
    assert has_element?(view, "#hub-command", "The hub gets it in the next half minute.")
    render_hook(view, "maker:command_done", %{"maker" => "hub", "error" => "token"})
    assert has_element?(view, "#hub-command", "Home hub does not accept the pairing code.")
    render_hook(view, "maker:command_done", %{"maker" => "hub", "error" => "other"})
    assert has_element?(view, "#hub-command", "Home hub did not do it. Try again.")
    render_hook(view, "maker:command_done", %{"maker" => "pecron"})
    # No keys: no command.
    render_submit(view, "maker_hub_link", %{})
    refute_push_event(view, "maker:hub_command", %{keys: []})
    # Unlink one device.
    view |> element("#hub-unlink-AABBCCDDEE01") |> render_click()
    assert_push_event(view, "maker:hub_command", %{cmd: "unlink", keys: ["AABBCCDDEE01"]})
    render_click(view, "maker_hub_unlink", %{})

    render_hook(view, "maker:command_done", %{"maker" => "hub", "error" => "other"})

    # A new key of a station that gave no key, after a question of the
    # browser.
    assert has_element?(view, "#hub-new-key-help")
    assert has_element?(view, "#hub-new-key-AABBCCDDEE02[data-confirm]")
    refute has_element?(view, "#hub-new-key-5037CD3A3B91")
    refute has_element?(view, "#hub-new-key-AABBCCDDEE01")
    view |> element("#hub-new-key-AABBCCDDEE02") |> render_click()
    assert_push_event(view, "maker:hub_command", %{cmd: "new_key", keys: ["AABBCCDDEE02"]})
    render_click(view, "maker_hub_new_key", %{})
    render_hook(view, "maker:command_done", %{"maker" => "hub", "error" => "other"})

    # The hub tells what it did, or why it did not.
    hub_state(view, %{"setup" => %{"cmd" => "link", "state" => "done", "devices" => []}})
    assert has_element?(view, "#hub-setup", "Done. The hub reads its devices now.")
    hub_state(view, %{"setup" => %{"cmd" => "link", "state" => "working"}})
    assert has_element?(view, "#hub-setup", "The hub does it now.")
    hub_state(view, %{"setup" => %{"cmd" => "new_key", "state" => "working"}})
    assert has_element?(view, "#hub-setup", "The hub asks Pecron for a new key.")

    hub_state(view, %{
      "setup" => %{
        "cmd" => "new_key",
        "state" => "done",
        "devices" => [%{"key" => "AABBCCDDEE02", "model" => "E3600", "ok" => true}]
      }
    })

    assert has_element?(view, "#hub-setup", "Pecron made a new key.")
    assert has_element?(view, "#hub-link input[value='AABBCCDDEE02']:not([disabled])")
    refute has_element?(view, "#hub-new-key-help")

    hub_state(view, %{
      "setup" => %{"cmd" => "sign_in", "state" => "failed", "error" => "Wrong password."}
    })

    assert has_element?(view, "#hub-setup", "Wrong password.")
    hub_state(view, %{"setup" => %{"state" => "failed"}})
    assert has_element?(view, "#hub-setup", "The hub did not do it.")
    hub_state(view, %{"setup" => %{"cmd" => "sign_in", "state" => "done", "devices" => []}})
    assert has_element?(view, "#hub-setup", "The account has no devices.")
    hub_state(view, %{"setup" => %{"state" => "other"}})
    refute has_element?(view, "#hub-setup")
    # A payload that the page cannot read changes nothing.
    render_hook(view, "maker:hub", %{"maker" => "hub", "hub" => "x"})
    render_hook(view, "maker:hub", %{"maker" => "pecron"})
    refute has_element?(view, "#hub-setup")
    # A command with its id: the card shows that the hub works and the keys
    # wait, until the hub tells the end of that command.
    render_hook(view, "maker:command_start", %{"maker" => "hub", "cmd" => "sign_in"})
    render_hook(view, "maker:command_start", %{"maker" => "pecron"})
    assert has_element?(view, "#hub-command .loading")
    assert has_element?(view, "#hub-command", "The app sends it to the hub.")
    assert has_element?(view, "#hub-sign-in button[disabled]")

    render_hook(view, "maker:command_done", %{
      "maker" => "hub",
      "cmd" => "sign_in",
      "id" => "c10"
    })

    assert has_element?(view, "#hub-command", "The hub gets it in the next half minute.")
    hub_state(view, %{"setup" => %{"id" => "c9", "cmd" => "link", "state" => "done"}})
    assert has_element?(view, "#hub-command", "The hub gets it in the next half minute.")
    refute has_element?(view, "#hub-setup")
    hub_state(view, %{"setup" => %{"id" => "c10", "cmd" => "sign_in", "state" => "working"}})
    assert has_element?(view, "#hub-command .loading")
    assert has_element?(view, "#hub-command", "The hub signs in to your account.")
    refute has_element?(view, "#hub-setup")

    hub_state(view, %{
      "setup" => %{
        "id" => "c10",
        "cmd" => "sign_in",
        "state" => "done",
        "devices" => [%{"key" => "AABBCCDDEE02", "ok" => false}]
      }
    })

    refute has_element?(view, "#hub-command")
    assert has_element?(view, "#hub-setup", "Select the ones to link")
    refute has_element?(view, "#hub-sign-in button[disabled]")
    assert has_element?(view, "#hub-new-key-AABBCCDDEE02:not([disabled])")

    # A disconnect forgets the hub.
    hub(view, "none")
    hub(view, "connected")
    refute has_element?(view, "#hub-command")
    render_submit(view, "maker_hub_link", %{"keys" => ["5037CD3A3B91"]})
    assert has_element?(view, "#hub-command")
    hub(view, "offline", "unreachable")
    render_submit(view, "maker_hub_link", %{"keys" => ["5037CD3A3B91"]})
    refute has_element?(view, "#hub-sign-in")

    {view, id} = station_page(conn)
    hub(view, "connected")
    hub_stations(view, [f5000()])
    assert has_element?(view, "#maker-choice-0", "Home F5000 (F5000LFP)")
    view |> element("#maker-choice-0") |> render_click()
    assert build_of(view).units == %{id => "hub:5037CD3A3B91"}
    {:ok, station} = Build.item(build_of(view), id)
    assert station.params["model"] == "pecron_f5000lfp"
    assert has_element?(view, "#hub-battery", "44%")
    assert has_element?(view, "#hub-input", "401 W")
    assert has_element?(view, "#hub-output", "354 W")
    # A station that tells no switch: the rows have no switch.
    refute has_element?(view, "#hub-switch-ac")
    refute has_element?(view, "#hub-charge")

    assert Enum.map(
             MakerLink.station(:sys.get_state(view.pid).socket.assigns, id).switches,
             & &1.state
           ) ==
             ["none", "none"]
  end

  test "a home hub: the switches and the speed of the AC charge of a station", %{conn: conn} do
    {view, id} = station_page(conn)
    hub(view, "connected")
    hub_stations(view, [f5000(%{"ac" => "on", "dc" => "off", "charge" => 30})])
    view |> element("#maker-choice-0") |> render_click()
    assert has_element?(view, "#hub-switch-ac[aria-checked=true]")
    assert has_element?(view, "#hub-switch-dc[aria-checked=false]")
    assert has_element?(view, "#hub-charge option[value='30'][selected]")
    assert has_element?(view, "#hub-charge-state", "It is 30%.")
    # Each change asks first.
    assert has_element?(view, ~s(#hub-switch-ac[data-confirm="Turn the AC outlets off?"]))
    assert has_element?(view, ~s(#hub-switch-dc[data-confirm="Turn the DC outlets on?"]))
    assert has_element?(view, "#hub-charge-set[data-confirm]")

    # A switch: the hook asks the hub. The hub tells the end.
    view |> element("#hub-switch-dc") |> render_click()

    assert_push_event(view, "maker:control", %{
      maker: "hub",
      device: "5037CD3A3B91",
      part: "dc",
      on: true
    })

    assert has_element?(view, "#hub-dc-state", "Home hub turns it on.")

    render_hook(view, "maker:control_done", %{
      "maker" => "hub",
      "device" => "5037CD3A3B91",
      "part" => "dc",
      "error" => "unchanged"
    })

    assert has_element?(view, "#hub-dc-state", "The station did not change.")

    for {error, text} <- [
          {"refused", "The station did not take the change."},
          {"unknown", "The station did not tell its new state."},
          {"station", "The home hub cannot reach the station now."}
        ] do
      view |> element("#hub-switch-ac") |> render_click()

      render_hook(view, "maker:control_done", %{
        "maker" => "hub",
        "device" => "5037CD3A3B91",
        "part" => "ac",
        "error" => error
      })

      assert has_element?(view, "#hub-ac-state", text)
    end

    # The speed of the AC charge: only a speed in steps of 10 %.
    render_change(view, "maker_charge", %{"item" => id, "value" => "25"})
    render_change(view, "maker_charge", %{"item" => id, "value" => "x"})
    render_change(view, "maker_charge", %{"item" => "other", "value" => "20"})
    refute_push_event(view, "maker:control", %{part: "charge"})
    view |> element("#hub-charge-form") |> render_submit(%{"value" => "20"})

    assert_push_event(view, "maker:control", %{
      maker: "hub",
      device: "5037CD3A3B91",
      part: "charge",
      value: 20
    })

    assert has_element?(view, "#hub-charge[disabled]")
    assert has_element?(view, "#hub-charge option[value='20'][selected]")
    assert has_element?(view, "#hub-charge-state", "The home hub sets it to 20%.")
    # While the change waits, a new speed does nothing.
    render_change(view, "maker_charge", %{"item" => id, "value" => "10"})
    refute_push_event(view, "maker:control", %{part: "charge", value: 10})

    render_hook(view, "maker:control_done", %{
      "maker" => "hub",
      "device" => "5037CD3A3B91",
      "part" => "charge",
      "error" => "unchanged"
    })

    assert has_element?(view, "#hub-charge-state", "The station did not change.")
    assert has_element?(view, "#hub-charge-state", "It is 30%.")

    render_hook(view, "maker:control_done", %{
      "maker" => "hub",
      "device" => "5037CD3A3B91",
      "part" => "charge"
    })

    view |> element("#hub-charge-form") |> render_submit(%{"value" => "20"})

    render_hook(view, "maker:control_done", %{
      "maker" => "hub",
      "device" => "5037CD3A3B91",
      "part" => "charge"
    })

    hub_stations(view, [f5000(%{"ac" => "on", "dc" => "on", "charge" => 21.5})])
    assert has_element?(view, "#hub-charge option[value='20'][selected]")
    assert has_element?(view, "#hub-charge-state", "It is 22%.")

    # A station that the hub cannot reach: no change.
    hub_stations(view, [f5000(%{"online" => false, "charge" => 20, "ac" => "on"})])
    assert has_element?(view, "#hub-charge[disabled]")
    assert has_element?(view, "#hub-charge-state", "The home hub cannot reach the station now.")
    # A speed out of range is no speed.
    hub_stations(view, [f5000(%{"charge" => 120})])
    refute has_element?(view, "#hub-charge")
  end

  test "a home hub: the rules of a station", %{conn: conn} do
    {view, _id} = station_page(conn)
    hub(view, "connected")
    hub_stations(view, [f5000(%{"ac" => "on", "charge" => 30})])
    view |> element("#maker-choice-0") |> render_click()
    assert has_element?(view, "#hub-rules-wait")
    refute has_element?(view, "#hub-rule-form")
    # Before the page knows the rules, no rule goes.
    render_click(view, "hub_rule_delete", %{"id" => "r1"})
    refute_push_event(view, "maker:hub_rules", %{})

    rules = [
      %{
        "id" => "r1",
        "key" => "5037CD3A3B91",
        "on" => true,
        "when" => "output",
        "max" => 1300,
        "for" => 30,
        "part" => "charge",
        "value" => 30
      },
      %{
        "id" => "r2",
        "key" => "5037CD3A3B91",
        "on" => true,
        "when" => "output",
        "min" => 1300,
        "max" => 2000,
        "part" => "charge",
        "value" => 20
      },
      %{
        "id" => "r3",
        "key" => "5037CD3A3B91",
        "on" => false,
        "when" => "battery",
        "min" => 90,
        "part" => "ac",
        "value" => 0
      },
      %{
        "id" => "r4",
        "key" => "AABBCCDDEE01",
        "on" => true,
        "when" => "grid",
        "min" => 10,
        "part" => "dc",
        "value" => 1
      },
      %{
        "id" => "bad",
        "key" => "5037CD3A3B91",
        "when" => "output",
        "part" => "charge",
        "value" => 30
      },
      %{
        "id" => "bad2",
        "key" => "5037CD3A3B91",
        "when" => "output",
        "min" => 5,
        "max" => 1,
        "part" => "ac",
        "value" => 1
      },
      %{
        "id" => "bad3",
        "key" => "5037CD3A3B91",
        "when" => "x",
        "min" => 5,
        "part" => "ac",
        "value" => 1
      },
      %{
        "id" => "bad4",
        "key" => "5037CD3A3B91",
        "when" => "output",
        "min" => 5,
        "part" => "ups",
        "value" => 1
      },
      %{
        "id" => "bad5",
        "key" => "5037CD3A3B91",
        "when" => "output",
        "min" => 5,
        "for" => 9999,
        "part" => "ac",
        "value" => 1
      },
      "x"
    ]

    states = [
      %{"id" => "r1", "active" => true},
      %{"id" => "r2", "changed" => 1_797_800_000_000, "error" => "unchanged"},
      %{"id" => "r3"},
      %{"id" => "bad id!"},
      5
    ]

    hub_state(view, %{"rules" => rules, "rule_states" => states})
    assert has_element?(view, "#hub-rules-title", "Rules (2 on)")

    assert has_element?(
             view,
             "#hub-rule-r1",
             "When Power out is under 1,300 W for 30 seconds: set the AC charge speed to 30%."
           )

    assert has_element?(view, "#hub-rule-r1", "It sets its part now.")

    assert has_element?(
             view,
             "#hub-rule-r2",
             "When Power out is from 1,300 W to under 2,000 W: set the AC charge speed to 20%."
           )

    assert has_element?(
             view,
             "#hub-rule-r2",
             "Its last change did not work: The station did not change."
           )

    assert has_element?(
             view,
             "#hub-rule-r3",
             "When Battery level is 90% or more: turn the AC outlets off."
           )

    assert has_element?(view, "#hub-rule-r3", "Off.")
    assert has_element?(view, "#hub-rule-toggle-r3", "Turn on")
    refute has_element?(view, "#hub-rule-r4")
    refute has_element?(view, "#hub-rule-bad")

    # A rule goes off: the page sends all the rules of the hub.
    view |> element("#hub-rule-toggle-r1") |> render_click()
    assert_push_event(view, "maker:hub_rules", %{rules: sent})

    assert Enum.map(sent, &{&1.id, &1.on}) == [
             {"r1", false},
             {"r2", true},
             {"r3", false},
             {"r4", true}
           ]

    assert hd(sent).when == "output"
    assert has_element?(view, "#hub-rules-status", "The app sends it to the hub.")
    assert has_element?(view, "#hub-rule-toggle-r1[disabled]")
    # While the rules wait, no new list goes.
    render_click(view, "hub_rule_delete", %{"id" => "r2"})
    refute_push_event(view, "maker:hub_rules", %{})
    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "rules", "id" => "c20"})
    assert has_element?(view, "#hub-rules-status", "The hub gets it in the next half minute.")

    hub_state(view, %{
      "rules" => rules,
      "setup" => %{"id" => "c20", "cmd" => "rules", "state" => "done"}
    })

    assert has_element?(view, "#hub-rules-status", "The hub runs the new rules.")
    # A different command later: no status of the rules.
    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "link", "id" => "c21"})

    hub_state(view, %{
      "rules" => rules,
      "setup" => %{"id" => "c21", "cmd" => "link", "state" => "done"}
    })

    assert has_element?(view, "#hub-rules-status")
    refute has_element?(view, "#hub-rules-status", "The hub runs the new rules.")

    # A rule goes.
    view |> element("#hub-rule-delete-r2") |> render_click()
    assert_push_event(view, "maker:hub_rules", %{rules: sent})
    assert Enum.map(sent, & &1.id) == ["r1", "r3", "r4"]

    hub_state(view, %{
      "rules" => rules,
      "setup" => %{"id" => "c22", "cmd" => "rules", "state" => "failed", "error" => "Not taken."}
    })

    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "rules", "id" => "c22"})
    assert has_element?(view, "#hub-rules-status", "Not taken.")

    # A rule that is not there: nothing goes.
    render_click(view, "hub_rule_toggle", %{"id" => "gone"})
    render_click(view, "hub_rule_delete", %{"id" => "gone"})
    render_click(view, "hub_rule_toggle", %{})
    refute_push_event(view, "maker:hub_rules", %{})

    # A new rule from the form.
    view
    |> element("#hub-rule-form")
    |> render_submit(%{
      "when" => "output",
      "min" => "2800",
      "max" => "",
      "for" => "",
      "then" => "charge:0"
    })

    assert_push_event(view, "maker:hub_rules", %{rules: sent})
    new = List.last(sent)
    assert %{key: "5037CD3A3B91", on: true, when: "output", min: 2800.0, max: nil, for: 0} = new
    assert %{part: "charge", value: 0} = new
    assert new.id =~ ~r/\Ar[0-9a-f]{12}\z/
    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "rules", "id" => "c23"})

    hub_state(view, %{
      "rules" => rules,
      "setup" => %{"id" => "c23", "cmd" => "rules", "state" => "done"}
    })

    for {params, error} <- [
          {%{"when" => "output", "min" => "", "max" => "", "then" => "ac:1"},
           "Give a lowest number, a highest number, or both."},
          {%{"when" => "output", "min" => "20", "max" => "10", "then" => "ac:1"},
           "The lowest number must be less than the highest."},
          {%{"when" => "output", "min" => "x", "then" => "ac:1"},
           "A number of the rule is not a number from 0 to 1,000,000."},
          {%{"when" => "output", "min" => "1", "for" => "5000", "then" => "ac:1"},
           "The wait is a whole number of seconds from 0 to 3,600."},
          {%{"when" => "other", "min" => "1", "then" => "ac:1"}, "The rule is not complete."},
          {%{"when" => "output", "min" => "1", "then" => "ac:2"}, "The rule is not complete."},
          {%{"when" => "output", "min" => "1", "then" => "charge:x"},
           "The rule is not complete."},
          {%{"when" => "output", "min" => "1"}, "The rule is not complete."},
          {%{"when" => "output", "min" => 1, "then" => "ac:1"}, "The rule is not complete."},
          {%{"when" => "output", "min" => "1", "for" => 1, "then" => "ac:1"},
           "The rule is not complete."}
        ] do
      render_click(view, "hub_rule_add", Map.put(params, "key", "5037CD3A3B91"))
      assert has_element?(view, "#hub-rule-error", error)
    end

    refute_push_event(view, "maker:hub_rules", %{})
    # A station that the hub does not read: no rule.
    render_click(view, "hub_rule_add", %{
      "key" => "AABBCCDDEE09",
      "when" => "output",
      "min" => "1"
    })

    render_click(view, "hub_rule_add", %{"when" => "output"})

    # The hub takes at most 24 rules.
    many =
      for n <- 1..24,
          do: %{
            "id" => "m#{n}",
            "key" => "5037CD3A3B91",
            "when" => "output",
            "min" => n,
            "part" => "dc",
            "value" => 1
          }

    hub_state(view, %{
      "rules" => many,
      "setup" => %{"id" => "c23", "cmd" => "rules", "state" => "done"}
    })

    assert has_element?(view, "#hub-rule-add[disabled]")

    render_click(view, "hub_rule_add", %{
      "key" => "5037CD3A3B91",
      "when" => "output",
      "min" => "1",
      "then" => "ac:1"
    })

    assert has_element?(view, "#hub-rule-error", "The hub takes at most 24 rules.")
    assert has_element?(view, "#hub-rules-title", "Rules (0 on)")
    hub_state(view, %{"rules" => [], "rule_states" => "x"})
    assert has_element?(view, "#hub-rules-none")

    # A rule state with other errors, and a rule that made a change.
    hub_state(view, %{
      "rules" => Enum.take(rules, 3),
      "rule_states" => [
        %{"id" => "r1", "error" => "busy"},
        %{"id" => "r2", "changed" => 5},
        %{"id" => "r3", "error" => "nopart"}
      ]
    })

    assert has_element?(view, "#hub-rule-r1", "The home hub cannot reach the station now.")
    assert has_element?(view, "#hub-rule-r2", "It made a change before. It waits now.")
    assert has_element?(view, "#hub-rule-r3", "Off.")
    view |> element("#hub-rule-toggle-r3") |> render_click()

    hub_state(view, %{
      "rules" => [%{Enum.at(rules, 2) | "on" => true}],
      "rule_states" => [%{"id" => "r3", "error" => "nopart"}]
    })

    assert has_element?(view, "#hub-rule-r3", "Home hub did not do it.")

    hub_state(view, %{
      "rules" => [%{Enum.at(rules, 2) | "on" => true}],
      "rule_states" => [%{"id" => "r3"}]
    })

    assert has_element?(view, "#hub-rule-r3", "It waits.")

    assert has_element?(
             view,
             "#hub-rule-r3",
             "When Battery level is 90% or more: turn the AC outlets off."
           )

    # A disconnect forgets the rules.
    hub(view, "none")
    hub(view, "connected")
    hub_stations(view, [f5000(%{"ac" => "on"})])
    refute has_element?(view, "#hub-rules-status", "The")
    refute has_element?(view, "#hub-rule-error")
  end

  test "EcoFlow: the card has the region and the two keys, and they do not go to the LiveView",
       %{conn: conn} do
    view = open(conn, ~p"/settings", preset())
    ecoflow(view, "none")
    status(view, "none")
    assert has_element?(view, "#ecoflow-card h2", "EcoFlow")
    assert has_element?(view, "#ecoflow-card", "This page calls EcoFlow directly")
    assert has_element?(view, "#ecoflow-card", "developer.ecoflow.com")
    assert has_element?(view, "#ecoflow-card", "developer-eu.ecoflow.com in Europe")

    assert has_element?(
             view,
             "#ecoflow-card",
             "The app knows the DELTA Pro, the DELTA Pro 3 and the DELTA Pro Ultra."
           )

    # The first region is the region that the browser shows first.
    assert has_element?(view, "#ecoflow-region option:first-child[value=americas]")

    assert has_element?(
             view,
             ~s(#ecoflow-form[data-maker=ecoflow] select[name=region] option[value=americas])
           )

    assert has_element?(view, ~s(#ecoflow-form option[value=europe]))

    for name <- ~w(access_key secret_key) do
      assert has_element?(
               view,
               ~s(#ecoflow-form input[name=#{name}][type=password][autocomplete=off])
             )
    end

    refute has_element?(view, ~s(#ecoflow-form input[name=token]))
    form = view |> element("#ecoflow-form") |> render()
    assert form =~ "maker:connect"
    refute form =~ ~s(phx-submit="maker)

    # The card of Pecron keeps its token.
    assert has_element?(view, ~s(#pecron-form input[name=token]))

    ecoflow(view, "none", "format")
    assert has_element?(view, "#ecoflow-error", "Put the access key and the secret key")
    assert has_element?(view, "#ecoflow-card", "try the other region")

    # Before the first keys, no region is selected: the browser shows the
    # first one. A patch does not change the choice of the person.
    refute has_element?(view, "#ecoflow-region option[selected]")
    assert has_element?(view, ~s(#ecoflow-region[phx-update=ignore]))

    # The person connects with keys of Europe, and EcoFlow refuses them.
    # The form comes again with the region of the keys.
    ecoflow(view, "connecting", nil, "europe")
    refute has_element?(view, "#ecoflow-form")
    ecoflow(view, "refused", "token", "europe")
    assert has_element?(view, "#ecoflow-region option[value=europe][selected]")
    refute has_element?(view, "#ecoflow-region option[value=americas][selected]")

    assert has_element?(
             view,
             "#ecoflow-status",
             "EcoFlow does not accept the keys. Look at the region, the keys and the clock of this device"
           )

    refute has_element?(view, "#ecoflow-error")

    # A region that the page does not know keeps the last region.
    ecoflow(view, "connecting", nil, "asia")
    ecoflow(view, "none", nil, "asia")
    assert has_element?(view, "#ecoflow-region option[value=europe][selected]")

    # With no WebCrypto, the page cannot sign a request. The status does
    # not tell of a new try.
    ecoflow(view, "offline", "crypto", "europe")

    assert has_element?(
             view,
             "#ecoflow-status",
             "The app cannot connect to EcoFlow in this browser."
           )

    assert has_element?(
             view,
             "#ecoflow-error",
             "This browser cannot sign the requests to EcoFlow. Open the app with an address that starts with https."
           )

    ecoflow(view, "connected")
    ecoflow_stations(view, [dp3()])
    assert has_element?(view, "#ecoflow-status", "Connected to EcoFlow: 1 station.")

    # The names of the makers of a list, one time each.
    assert MakerLink.names(~w(pecron pecron ecoflow ecoflow)) == "Pecron and EcoFlow"
    assert MakerLink.names(~w(ecoflow)) == "EcoFlow"

    assert MakerLink.message("storage", "ecoflow") =~ "cannot keep the keys"
    assert MakerLink.message("token", "ecoflow") == "EcoFlow does not accept the keys."
  end

  test "EcoFlow: a station links with its model, and its switches send a control", %{conn: conn} do
    {view, id} = station_page(conn)
    ecoflow(view, "connected")
    ecoflow_stations(view, [dp3()])
    assert has_element?(view, "#part-maker-title", "EcoFlow")
    assert has_element?(view, "#maker-choice-0", "Garage EcoFlow (Delta Pro 3)")

    # With the stations of the two makers, the title names the two.
    status(view, "connected")
    stations(view, [e3800()])
    assert has_element?(view, "#part-maker-title", "Pecron and EcoFlow")
    assert has_element?(view, "#maker-choice-1", "Garage EcoFlow (Delta Pro 3)")

    # The link: the model of the DELTA Pro 3, its numbers, and the 12 V
    # outlets.
    view |> element("#maker-choice-1") |> render_click()
    assert build_of(view).units == %{id => "ecoflow:DP3A"}
    {:ok, station} = Build.item(build_of(view), id)
    assert station.params["model"] == "ecoflow_delta_pro_3"
    assert has_element?(view, "#part-maker-title", "EcoFlow")
    refute has_element?(view, "#part-maker-title", "Pecron")
    assert has_element?(view, "#ecoflow-battery", "57%")
    assert has_element?(view, "#ecoflow-output", "2,310 W")
    assert has_element?(view, "#ecoflow-ac-label", "AC outlets")
    assert has_element?(view, "#ecoflow-dc-label", "12 V outlets")

    view |> element("#ecoflow-switch-ac") |> render_click()

    assert_push_event(view, "maker:control", %{
      maker: "ecoflow",
      device: "DP3A",
      part: "ac",
      on: false
    })

    render_hook(view, "maker:control_done", %{
      "maker" => "ecoflow",
      "device" => "DP3A",
      "part" => "ac",
      "error" => "denied"
    })

    assert has_element?(
             view,
             "#ecoflow-ac-state",
             "EcoFlow did not accept the keys for this control. It is on."
           )

    # The link of the other maker changes nothing here.
    status(view, "none")
    assert has_element?(view, "#ecoflow-switch-ac[aria-disabled=false]")
  end

  test "EcoFlow: a station that EcoFlow cannot reach keeps its switches, and tells no false text",
       %{conn: conn} do
    {view, id} = station_page(conn)
    ecoflow(view, "connected")
    ecoflow_stations(view, [dp3()])
    view |> element("#maker-choice-0") |> render_click()
    assert has_element?(view, "#ecoflow-switch-ac[aria-checked=true]")

    # EcoFlow does not give the state of the station now: the station
    # has no state of a switch. The switches stay, and they do not work.
    unreachable = dp3(%{"online" => false, "ac" => nil, "dc" => nil})
    ecoflow_stations(view, [unreachable])

    assert has_element?(
             view,
             "#maker-unreachable",
             "EcoFlow cannot reach the station now. These are its last numbers."
           )

    for part <- ~w(ac dc) do
      assert has_element?(view, "#ecoflow-switch-#{part}[aria-disabled=true]")
      assert has_element?(view, "#ecoflow-#{part}-state", "EcoFlow cannot reach the station now.")
      refute has_element?(view, "#ecoflow-#{part}-state", "no switch")
    end

    # A new page whose first list has such a station: the hook has no
    # last parts, so all the parts are nil. The page does not know its
    # switches: it shows none, and no "no switch". It has no numbers, so
    # it does not tell "These are its last numbers."
    no_parts = Map.new(~w(battery input output ac dc), &{&1, nil})
    view = open(conn, ~p"/inside?#{[item: id]}", build_of(view))
    ecoflow(view, "connected")
    ecoflow_stations(view, [dp3(Map.put(no_parts, "online", false))])
    assert has_element?(view, "#maker-unreachable", "EcoFlow cannot reach the station now.")
    refute has_element?(view, "#maker-notes", "These are its last numbers.")
    assert has_element?(view, "#ecoflow-battery", "Not known")
    refute has_element?(view, "#ecoflow-ac")
    refute has_element?(view, "#ecoflow-dc")
    ecoflow(view, "offline", "timeout")
    assert has_element?(view, "#maker-offline", "The app cannot reach EcoFlow now.")
    refute has_element?(view, "#maker-notes", "These are its last numbers.")
    ecoflow(view, "none")
    assert has_element?(view, "#maker-closed", "The app has no link to EcoFlow now.")
    refute has_element?(view, "#maker-notes", "These are its last numbers.")

    # With no WebCrypto, the part tells why.
    ecoflow(view, "offline", "crypto")

    assert has_element?(
             view,
             "#maker-offline",
             "This browser cannot sign the requests to EcoFlow."
           )

    refute has_element?(view, "#maker-offline", "The app cannot reach EcoFlow now.")
    ecoflow(view, "connected")

    # One known number is enough for "These are its last numbers."
    ecoflow_stations(view, [dp3(Map.merge(no_parts, %{"online" => false, "battery" => 40}))])
    assert has_element?(view, "#maker-unreachable", "These are its last numbers.")

    # The state comes: the switches come.
    ecoflow_stations(view, [dp3()])
    assert has_element?(view, "#ecoflow-switch-ac[aria-checked=true]")
    assert has_element?(view, "#ecoflow-switch-dc[aria-checked=false]")

    # A station that the maker can reach, with no state of a switch: it
    # has no such switch.
    ecoflow_stations(view, [dp3(%{"dc" => nil})])
    assert has_element?(view, "#ecoflow-dc-state", "EcoFlow has no switch for it.")

    # A station that the maker can reach, with no state of any switch, has
    # no switch. When EcoFlow then cannot reach it, it still has none.
    ecoflow_stations(view, [dp3(%{"ac" => nil, "dc" => nil})])
    ecoflow_stations(view, [unreachable])

    for part <- ~w(ac dc) do
      assert has_element?(view, "#ecoflow-#{part}-state", "EcoFlow has no switch for it.")
    end
  end

  property "the page keeps the stations that it can read, and nothing else" do
    number =
      one_of([
        constant(nil),
        integer(-10..110),
        integer(999_990..1_000_010),
        float(min: -10.0, max: 1.1e6),
        constant("9")
      ])

    switch = member_of([nil, "on", "off", "unknown", true])

    check all(
            battery <- number,
            output <- number,
            ac <- switch,
            id <- member_of(["dev_1", "a b", ""])
          ) do
      sent = e3800(%{"id" => id, "battery" => battery, "output" => output, "ac" => ac})
      result = MakerLink.read_stations([sent])

      good_number = fn
        nil, _max -> true
        value, max when is_number(value) -> value >= 0 and value <= max
        _value, _max -> false
      end

      read = fn value, max -> if is_number(value) and good_number.(value, max), do: value end

      if id == "dev_1" do
        assert [station] = result
        assert station["battery"] == read.(battery, 100)
        assert station["output"] == read.(output, 1_000_000)
        assert station["ac"] == if(ac in ["on", "off"], do: ac)
      else
        assert result == :error
      end
    end
  end
end
