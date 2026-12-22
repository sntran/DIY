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
        "solar" => 401,
        "ac_out" => 354,
        "volts" => 51.23,
        "dc_out" => "x"
      },
      fields
    )
  end

  test "a home hub: the card takes a pairing code, and gives the hub its devices", %{
    conn: conn
  } do
    # The card is on the panel of the router of the hub, an item in a room.
    build = preset()
    living = Enum.find(build.rooms, &(&1.name == "Living room")).id
    {:ok, build, router} = Build.add_item(build, living, "home_hub")
    view = open(conn, ~p"/inside?#{[item: router]}", build)
    assert has_element?(view, "#part-hub-title", "Home hub")
    refute has_element?(view, "#hub-card h2")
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

    # The panel has the state of the link: the screen on the model has the
    # update, the sign-in and the devices.
    hub(view, "connected")
    refute has_element?(view, "#part-hub #hub-update")
    refute has_element?(view, "#part-hub #hub-sign-in")

    # The key Update of the screen asks the hook, one ask at a time.
    view |> element("#hub-screen-update") |> render_click()
    assert_push_event(view, "maker:update", %{maker: "hub"})
    assert has_element?(view, "#hub-screen-update[disabled]")
    assert has_element?(view, "#hub-screen-status", "The app asks the hub to update.")
    render_click(view, "maker_update", %{"maker" => "hub"})
    render_click(view, "maker_update", %{"maker" => "pecron"})
    render_hook(view, "maker:update_done", %{"maker" => "hub"})
    assert has_element?(view, "#hub-screen-status", "The hub looks for a new version")
    refute has_element?(view, "#hub-screen-update[disabled]")
    # An end with no ask that waits changes nothing.
    render_hook(view, "maker:update_done", %{"maker" => "hub", "error" => "token"})
    assert has_element?(view, "#hub-screen-status", "The hub looks for a new version")
    render_hook(view, "maker:update_done", %{"maker" => "pecron"})
    view |> element("#hub-screen-update") |> render_click()
    render_hook(view, "maker:update_done", %{"maker" => "hub", "error" => "token"})

    assert has_element?(
             view,
             "#hub-screen-status",
             "Home hub does not accept the pairing code."
           )

    view |> element("#hub-screen-update") |> render_click()
    render_hook(view, "maker:update_done", %{"maker" => "hub", "error" => "other"})
    assert has_element?(view, "#hub-screen-status", "Home hub did not do it. Try again.")
    # A disconnect ends the ask.
    hub(view, "none")
    hub(view, "connected")
    refute has_element?(view, "#hub-screen-status")

    # The sign-in on the screen goes to the hook, with the password, not to
    # the LiveView.
    render_click(view, "hub_page", %{"page" => "sign_in"})
    assert has_element?(view, ~s(#hub-screen-sign-in[phx-submit*="maker:hub_sign_in"]))
    assert has_element?(view, "#hub-screen-sign-in input[name=maker][value=pecron]")
    assert has_element?(view, "#hub-screen-sign-in input[name=password][type=password]")

    assert has_element?(
             view,
             "#hub-screen-sign-in select[name=region] option[value=eu]",
             "Europe"
           )

    render_click(view, "hub_page", %{"page" => "home"})

    hub_state(view, %{
      "version" => "0.3.0",
      "setup" => %{"cmd" => "sign_in", "state" => "working"}
    })

    assert has_element?(view, "#hub-screen", "Home hub 0.3.0")
    assert has_element?(view, "#hub-screen-status", "The hub signs in to your account.")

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

    assert has_element?(view, "#hub-screen-status", "Scan, then pick a station to link it")

    # Link: the hook seals the command with the device keys.
    render_click(view, "maker_hub_link", %{"keys" => ["5037CD3A3B91", "bad key!"]})
    assert_push_event(view, "maker:hub_command", %{cmd: "link", keys: ["5037CD3A3B91"]})
    assert has_element?(view, "#hub-screen-status", "The app sends it to the hub.")
    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "link"})
    assert has_element?(view, "#hub-screen-status", "The hub gets it in the next half minute.")
    render_hook(view, "maker:command_done", %{"maker" => "hub", "error" => "token"})
    assert has_element?(view, "#hub-screen-status", "Home hub does not accept the pairing code.")
    render_hook(view, "maker:command_done", %{"maker" => "hub", "error" => "other"})
    assert has_element?(view, "#hub-screen-status", "Home hub did not do it. Try again.")
    render_hook(view, "maker:command_done", %{"maker" => "pecron"})
    # No keys: no command.
    render_click(view, "maker_hub_link", %{})
    refute_push_event(view, "maker:hub_command", %{keys: []})
    # Unlink one device.
    render_click(view, "maker_hub_unlink", %{"key" => "AABBCCDDEE01"})
    assert_push_event(view, "maker:hub_command", %{cmd: "unlink", keys: ["AABBCCDDEE01"]})
    render_click(view, "maker_hub_unlink", %{})
    render_hook(view, "maker:command_done", %{"maker" => "hub", "error" => "other"})

    # Watch a device from the router: it needs no key.
    render_click(view, "maker_hub_watch", %{"key" => "AABBCCDDEE03"})
    assert_push_event(view, "maker:hub_command", %{cmd: "watch", keys: ["AABBCCDDEE03"]})
    render_click(view, "maker_hub_watch", %{})
    render_click(view, "maker_hub_unwatch", %{})
    render_hook(view, "maker:command_done", %{"maker" => "hub", "error" => "other"})

    # A new key of a station that gave no key: the screen of the device has
    # the key, after a question of the browser.
    hub_state(view, %{
      "setup" => %{
        "cmd" => "sign_in",
        "state" => "done",
        "devices" => [
          %{"key" => "5037CD3A3B91", "ok" => true},
          %{"key" => "AABBCCDDEE02", "ok" => false}
        ]
      },
      "scan" => %{
        "devices" => [
          %{
            "key" => "aabbccddee02",
            "mac" => "aa:bb:cc:dd:ee:02",
            "maker" => "pecron",
            "device_key" => "AABBCCDDEE02",
            "name" => "E3600_BE48"
          },
          %{
            "key" => "5037cd3a3b91",
            "mac" => "50:37:cd:3a:3b:91",
            "maker" => "pecron",
            "device_key" => "5037CD3A3B91"
          }
        ]
      }
    })

    render_click(view, "hub_page", %{"page" => "device", "key" => "aabbccddee02"})
    assert has_element?(view, "#hub-screen-new-key[data-confirm]", "Make a new key")
    refute has_element?(view, "#hub-screen-link")
    assert has_element?(view, "#hub-screen-status", "Home hub did not do it. Try again.")
    view |> element("#hub-screen-new-key") |> render_click()
    assert_push_event(view, "maker:hub_command", %{cmd: "new_key", keys: ["AABBCCDDEE02"]})
    render_click(view, "maker_hub_new_key", %{})
    render_hook(view, "maker:command_done", %{"maker" => "hub", "error" => "other"})
    # A station with its key has the key Link, not a new key.
    render_click(view, "hub_page", %{"page" => "device", "key" => "5037cd3a3b91"})
    refute has_element?(view, "#hub-screen-new-key")
    assert has_element?(view, "#hub-screen-link")

    # The hub tells what it did, or why it did not.
    hub_state(view, %{"setup" => %{"cmd" => "link", "state" => "done", "devices" => []}})
    assert has_element?(view, "#hub-screen-status", "Home hub did not do it. Try again.")
    hub(view, "none")
    hub(view, "connected")
    render_click(view, "hub_page", %{"page" => "home"})
    hub_state(view, %{"setup" => %{"cmd" => "link", "state" => "done", "devices" => []}})
    assert has_element?(view, "#hub-screen-status", "Done. The hub reads its devices now.")
    hub_state(view, %{"setup" => %{"cmd" => "link", "state" => "working"}})
    assert has_element?(view, "#hub-screen-status", "The hub does it now.")
    hub_state(view, %{"setup" => %{"cmd" => "new_key", "state" => "working"}})
    assert has_element?(view, "#hub-screen-status", "The hub asks Pecron for a new key.")

    hub_state(view, %{
      "setup" => %{
        "cmd" => "new_key",
        "state" => "done",
        "devices" => [%{"key" => "AABBCCDDEE02", "model" => "E3600", "ok" => true}]
      }
    })

    assert has_element?(view, "#hub-screen-status", "Pecron made a new key.")

    # The hub tells what the router sees of each watched device.
    hub_state(view, %{
      "setup" => %{
        "cmd" => "watch",
        "state" => "done",
        "devices" => [%{"key" => "5037CD3A3B91", "ok" => false, "watched" => true}]
      },
      "watch" => [
        %{
          "key" => "b8d08f98c9db",
          "name" => "F5000LFP_C9DB",
          "model" => "F5000LFP",
          "mac" => "b8:d0:8f:98:c9:db",
          "when" => "Dec 22, 7:05 AM",
          "last" => %{
            "ip" => "192.168.8.50",
            "wifi" => %{
              "connected" => true,
              "iface" => "phy0-ap0",
              "signal" => -61,
              "rx_rate" => "72.2 Mbit/s"
            },
            "sources" => %{"wifi" => "hostapd"},
            "links" => [
              %{
                "proto" => "tcp",
                "remote" => "3.5.6.7",
                "port" => 8883,
                "state" => "ESTABLISHED",
                "quiet" => true
              },
              %{"proto" => "udp", "remote" => "192.168.8.1", "port" => "53"},
              5
            ]
          },
          "events" => [
            %{"text" => "The watch started.", "when" => "Dec 22, 7:05 AM"},
            %{"text" => "No time."},
            %{"text" => 5},
            "x"
          ],
          "capture" => %{"on" => true, "packets" => 12},
          "kept" => [
            %{"why" => "The device left the Wi-Fi.", "when" => "Dec 22, 9:14 AM", "files" => 4},
            %{"why" => "The address changed."},
            %{"why" => 5},
            "x"
          ]
        },
        %{
          "key" => "k2",
          "last" => %{"wifi" => %{"connected" => false}, "links" => []},
          "capture" => %{"error" => "The capture did not start: no right"},
          "events" => []
        },
        %{"key" => "k3", "last" => 5, "capture" => %{"packets" => 3}},
        %{"key" => "k4", "last" => %{"wifi" => %{"connected" => true, "signal" => "x"}}},
        %{"key" => "bad key!"},
        5
      ]
    })

    assert has_element?(
             view,
             "#hub-screen-status",
             "The hub watches the device from the router now."
           )

    render_click(view, "maker_hub_unwatch", %{"key" => "5037CD3A3B91"})
    assert_push_event(view, "maker:hub_command", %{cmd: "unwatch", keys: ["5037CD3A3B91"]})
    render_hook(view, "maker:command_done", %{"maker" => "hub", "error" => "other"})

    assert has_element?(
             view,
             "#hub-watch-wifi-b8d08f98c9db",
             "On the Wi-Fi (phy0-ap0), signal -61 dBm, 72.2 Mbit/s."
           )

    assert has_element?(
             view,
             "#hub-watch-links-b8d08f98c9db",
             "tcp 3.5.6.7:8883, ESTABLISHED, no data"
           )

    assert has_element?(view, "#hub-watch-links-b8d08f98c9db", "udp 192.168.8.1:")
    assert has_element?(view, "#hub-watch-capture-b8d08f98c9db", "12 so far")

    assert has_element?(
             view,
             "#hub-watch-events-b8d08f98c9db",
             "Dec 22, 7:05 AM: The watch started."
           )

    assert has_element?(view, "#hub-watch-events-b8d08f98c9db", "No time.")

    assert has_element?(
             view,
             "#hub-watch-kept-b8d08f98c9db",
             "Dec 22, 9:14 AM: The device left the Wi-Fi. (4 files)"
           )

    assert has_element?(view, "#hub-watch-kept-b8d08f98c9db", "The address changed. (0 files)")
    assert has_element?(view, "#hub-watch-kept-k2", "No odd moment yet.")
    assert has_element?(view, "#hub-watch-b8d08f98c9db", "F5000LFP_C9DB (F5000LFP)")
    assert has_element?(view, "#hub-watch-b8d08f98c9db", "Last look: Dec 22, 7:05 AM")
    assert has_element?(view, "#hub-watch-b8d08f98c9db", "Address: 192.168.8.50")
    assert has_element?(view, "#hub-watch-wifi-k2", "Not on the Wi-Fi of the router.")
    assert has_element?(view, "#hub-watch-k2", "No connections through the router.")
    assert has_element?(view, "#hub-watch-capture-k2", "no right")
    assert has_element?(view, "#hub-watch-wifi-k3", "does not tell")
    assert has_element?(view, "#hub-watch-capture-k3", "The capture is off. It kept 3 packets.")
    assert has_element?(view, "#hub-watch-k3", "Address: none")
    assert has_element?(view, "#hub-watch-wifi-k4", "On the Wi-Fi.")
    refute has_element?(view, "[id='hub-watch-bad key!']")

    hub(view, "none")
    hub(view, "connected")
    hub_state(view, %{"setup" => %{"cmd" => "unwatch", "state" => "done"}, "watch" => "x"})
    assert has_element?(view, "#hub-screen-status", "The hub stopped the watch.")
    refute has_element?(view, "#hub-watch")

    hub_state(view, %{
      "setup" => %{"cmd" => "sign_in", "state" => "failed", "error" => "Wrong password."}
    })

    assert has_element?(view, "#hub-screen-status", "Wrong password.")
    hub_state(view, %{"setup" => %{"state" => "failed"}})
    assert has_element?(view, "#hub-screen-status", "The hub did not do it.")
    hub_state(view, %{"setup" => %{"cmd" => "sign_in", "state" => "done", "devices" => []}})
    assert has_element?(view, "#hub-screen-status", "The account has no devices.")
    hub_state(view, %{"setup" => %{"state" => "other"}})
    refute has_element?(view, "#hub-screen-status")
    # A payload that the page cannot read changes nothing.
    render_hook(view, "maker:hub", %{"maker" => "hub", "hub" => "x"})
    render_hook(view, "maker:hub", %{"maker" => "pecron"})
    refute has_element?(view, "#hub-screen-status")
    # A command with its id: the screen shows that the hub works and the
    # keys wait, until the hub tells the end of that command.
    render_hook(view, "maker:command_start", %{"maker" => "hub", "cmd" => "sign_in"})
    render_hook(view, "maker:command_start", %{"maker" => "pecron"})
    assert has_element?(view, "#hub-screen-status", "The app sends it to the hub.")

    render_hook(view, "maker:command_done", %{
      "maker" => "hub",
      "cmd" => "sign_in",
      "id" => "c10"
    })

    assert has_element?(view, "#hub-screen-status", "The hub gets it in the next half minute.")
    hub_state(view, %{"setup" => %{"id" => "c9", "cmd" => "link", "state" => "done"}})
    assert has_element?(view, "#hub-screen-status", "The hub gets it in the next half minute.")
    hub_state(view, %{"setup" => %{"id" => "c10", "cmd" => "sign_in", "state" => "working"}})
    assert has_element?(view, "#hub-screen-status", "The hub signs in to your account.")
    render_click(view, "hub_page", %{"page" => "sign_in"})
    assert has_element?(view, "#hub-screen-sign-in button[disabled]")
    render_click(view, "hub_page", %{"page" => "home"})

    hub_state(view, %{
      "setup" => %{
        "id" => "c10",
        "cmd" => "sign_in",
        "state" => "done",
        "devices" => [%{"key" => "AABBCCDDEE02", "ok" => false}]
      }
    })

    assert has_element?(view, "#hub-screen-status", "Scan, then pick a station to link it")

    # A disconnect forgets the hub.
    hub(view, "none")
    hub(view, "connected")
    refute has_element?(view, "#hub-screen-status")
    render_click(view, "maker_hub_link", %{"keys" => ["5037CD3A3B91"]})
    assert has_element?(view, "#hub-screen-status")
    hub(view, "offline", "unreachable")
    render_click(view, "maker_hub_link", %{"keys" => ["5037CD3A3B91"]})
    refute has_element?(view, "#hub-screen-sign-in")
    assert has_element?(view, "#part-hub #hub-card")

    {view, id} = station_page(conn)
    hub(view, "connected")
    hub_stations(view, [f5000()])
    assert has_element?(view, "#maker-choice-0", "Home F5000 (F5000LFP)")
    view |> element("#maker-choice-0") |> render_click()
    assert build_of(view).units == %{id => "hub:5037CD3A3B91"}
    {:ok, station} = Build.item(build_of(view), id)
    assert station.params["model"] == "pecron_f5000lfp"
    # The F5000 has its touch screen on its model: the panel does not repeat
    # its numbers and its switches.
    assert has_element?(view, "#maker-screen-note", "Its numbers and its switches are there.")
    assert has_element?(view, "#item-stage-screen #station-screen")
    refute has_element?(view, "#hub-battery")
    refute has_element?(view, "#hub-switch-ac")
    refute has_element?(view, "#hub-charge")

    assert Enum.map(
             MakerLink.station(:sys.get_state(view.pid).socket.assigns, id).switches,
             & &1.state
           ) ==
             ["none", "none"]
  end

  test "the screen of the hub: on its model, its pages, and the scan of the network", %{
    conn: conn
  } do
    build = preset()
    living = Enum.find(build.rooms, &(&1.name == "Living room")).id
    {:ok, build, router} = Build.add_item(build, living, "home_hub")
    view = open(conn, ~p"/inside?#{[item: router]}", build)

    # The screen is on the model, small, and it takes taps at once.
    assert has_element?(view, "#item-stage-screen.stage-screen-tap #hub-screen[data-page=home]")
    refute has_element?(view, "#item-stage-screen-body[inert]")
    hub(view, "none")
    assert has_element?(view, "#hub-screen-pair")
    hub(view, "connected")
    hub_state(view, %{"version" => "0.4.7"})
    assert has_element?(view, "#hub-screen-state", "Connected")

    # Scan: the page, and the command to the hub with no keys.
    render_click(view, "hub_page", %{"page" => "scan"})
    assert has_element?(view, "#hub-screen[data-page=scan]", "No scan yet")
    render_click(view, "maker_hub_scan", %{})
    assert_push_event(view, "maker:hub_command", %{cmd: "scan", keys: []})
    assert has_element?(view, "#hub-screen-scan-title", "Scanning…")
    render_hook(view, "maker:command_done", %{"maker" => "hub", "id" => "s1"})

    hub_state(view, %{
      "version" => "0.4.7",
      "setup" => %{"id" => "s1", "cmd" => "scan", "state" => "done"},
      "scan" => %{
        "when" => "Dec 22, 9:00 AM",
        "devices" => [
          %{
            "key" => "5037cd3a3b91",
            "mac" => "50:37:cd:3a:3b:91",
            "ip" => "192.168.8.50",
            "wifi" => true,
            "signal" => -58.4,
            "maker" => "pecron",
            "device_key" => "5037CD3A3B91",
            "name" => "Home F5000",
            "model" => "F5000LFP",
            "linked" => false,
            "watched" => false
          },
          %{
            "key" => "aabbccddee02",
            "host" => "pixel-9",
            "maker" => "other",
            "device_key" => "bad key!"
          },
          %{"key" => "bad key!"},
          5
        ]
      }
    })

    assert has_element?(view, "#hub-screen-scan-title", "On your network: 2")
    assert has_element?(view, "#hub-screen-device-5037cd3a3b91", "Home F5000")
    assert has_element?(view, "#hub-screen-device-aabbccddee02", "Maker not known")

    # A device: its page, and its link to the hub.
    render_click(view, "hub_page", %{"page" => "device", "key" => "5037cd3a3b91"})
    assert has_element?(view, "#hub-screen[data-page=device]")
    assert has_element?(view, "#hub-screen-device-note", "Pecron · not linked")
    assert has_element?(view, "#hub-screen", "-58 dBm")

    assert has_element?(
             view,
             "#hub-screen-status",
             "The hub looked at the devices on its network."
           )

    view |> element("#hub-screen-link") |> render_click()
    assert_push_event(view, "maker:hub_command", %{cmd: "link", keys: ["5037CD3A3B91"]})
    render_hook(view, "maker:command_done", %{"maker" => "hub", "error" => "other"})

    # A page that the screen does not have changes nothing; a bad key is no
    # device.
    render_click(view, "hub_page", %{"page" => "reboot"})
    assert has_element?(view, "#hub-screen[data-page=device]")
    render_click(view, "hub_page", %{"page" => "device", "key" => "bad key!"})
    assert has_element?(view, "#hub-screen[data-page=scan]")
    render_click(view, "hub_page", %{"page" => "sign_in"})
    assert has_element?(view, "#hub-screen-sign-in[phx-submit*='maker:hub_sign_in']")

    # A scan with no list, and a state with no scan.
    hub_state(view, %{"scan" => %{"devices" => "x"}})
    render_click(view, "hub_page", %{"page" => "scan"})
    assert has_element?(view, "#hub-screen-scan-title", "On your network: 0")
    hub_state(view, %{"scan" => 5})
    assert has_element?(view, "#hub-screen-scan-title", "No scan yet")

    # With no link to the hub, a scan does not go.
    hub(view, "offline")
    render_click(view, "maker_hub_scan", %{})
    refute_push_event(view, "maker:hub_command", %{cmd: "scan"})
  end

  test "the link of the page of a hub: Rooms tells where the hub is, or how to add it", %{
    conn: conn
  } do
    # No hub in the house: the note says how to add it.
    view = open(conn, ~p"/inside", preset())
    refute has_element?(view, "#hub-paired")
    render_hook(view, "maker:paired", %{})
    assert has_element?(view, "#hub-paired", "open the room, tap Item, and pick Home hub")
    refute has_element?(view, "#hub-paired a")
    view |> element("#hub-paired-close") |> render_click()
    refute has_element?(view, "#hub-paired")

    # A hub in the house: the note links to it, and its panel has no note.
    build = preset()
    living = Enum.find(build.rooms, &(&1.name == "Living room")).id
    {:ok, build, router} = Build.add_item(build, living, "home_hub")
    view = open(conn, ~p"/inside", build)
    render_hook(view, "maker:paired", %{})
    assert has_element?(view, "#hub-paired", "Your home hub is paired with this app.")
    view |> element("#hub-paired a", "Open the home hub") |> render_click()
    assert_patch(view, ~p"/inside?#{[item: router]}")
    refute has_element?(view, "#hub-paired")
    assert has_element?(view, "#part-hub #hub-card")

    # Settings lists the hubs, with their links, and has no card of a hub.
    view = open(conn, ~p"/settings", build)
    refute has_element?(view, "#hub-card")
    refute has_element?(view, "#home-assistant-card")
    assert has_element?(view, "#settings-hub-#{router}", "Home hub")
    assert has_element?(view, "#settings-hubs li", "in Living room.")
    hub(view, "connected")
    assert has_element?(view, "#settings-hubs li", "in Living room: connected.")
    view |> element("#settings-hub-#{router}") |> render_click()
    assert_patch(view, ~p"/inside?#{[room: living, item: router]}")
    assert has_element?(view, "#part-hub #hub-card")

    view = open(conn, ~p"/settings", preset())
    assert has_element?(view, "#settings-no-hub", "pick Home hub or Home Assistant hub")
    # The cards of the clouds of the makers stay.
    assert has_element?(view, "#pecron-card")
  end

  test "a home hub: the switches, and the screen Input and Output Settings", %{conn: conn} do
    {view, id} = station_page(conn)
    hub(view, "connected")
    hub_stations(view, [f5000(%{"ac" => "on", "dc" => "off", "charge" => 30})])
    view |> element("#maker-choice-0") |> render_click()
    # The switches are on the touch screen of the station, not in the panel.
    refute has_element?(view, "#hub-switch-ac")
    render_click(view, "station_page", %{"page" => "control"})
    assert has_element?(view, "#screen-switch-ac[aria-checked=true]")
    assert has_element?(view, "#screen-switch-dc[aria-checked=false]")
    # Each change asks first.
    assert has_element?(view, ~s(#screen-switch-ac[data-confirm="Turn the AC outlets off?"]))
    assert has_element?(view, ~s(#screen-switch-dc[data-confirm="Turn the DC outlets on?"]))

    # A switch: the hook asks the hub. The hub tells the end.
    view |> element("#screen-switch-dc") |> render_click()

    assert_push_event(view, "maker:control", %{
      maker: "hub",
      device: "5037CD3A3B91",
      part: "dc",
      on: true
    })

    assert has_element?(view, "#screen-dc-state", "Home hub turns it on.")

    render_hook(view, "maker:control_done", %{
      "maker" => "hub",
      "device" => "5037CD3A3B91",
      "part" => "dc",
      "error" => "unchanged"
    })

    assert has_element?(view, "#screen-dc-state", "The station did not change.")

    for {error, text} <- [
          {"refused", "The station did not take the change."},
          {"unknown", "The station did not tell its new state."},
          {"station", "The home hub cannot reach the station now."}
        ] do
      render_click(view, "maker_switch", %{
        "item" => id,
        "maker" => "hub",
        "part" => "ac",
        "on" => "false"
      })

      render_hook(view, "maker:control_done", %{
        "maker" => "hub",
        "device" => "5037CD3A3B91",
        "part" => "ac",
        "error" => error
      })

      assert has_element?(view, "#screen-ac-state", text)
    end

    render_click(view, "station_page", %{"page" => "home"})

    # The touch screen of the station: its Menu, then the screen Input and
    # Output Settings.
    assert has_element?(view, "#station-screen[data-page=home]")
    view |> element("#screen-menu") |> render_click()
    assert has_element?(view, "#station-screen[data-page=menu]")
    view |> element("#screen-menu-io") |> render_click()
    # The screen Input and Output Settings: page 1 of 2, as on the station.
    assert has_element?(view, "#hub-io-page", "1/2")
    assert has_element?(view, "#hub-io-up[disabled]")
    assert has_element?(view, "#hub-io-charge", "AC Charging Speed")
    assert has_element?(view, "#hub-io-charge", "30 %")
    assert has_element?(view, "#hub-io-list", "DC output voltage and power")
    assert has_element?(view, "#hub-io-list", "AC input cutoff power")
    # On the touch screen, the key Back goes to the Menu. The panel has no
    # copy of the screen.
    assert has_element?(view, "#hub-io-back")
    refute has_element?(view, "#hub-screens")
    view |> element("#hub-io-down") |> render_click()
    assert has_element?(view, "#hub-io-page", "2/2")
    assert has_element?(view, "#hub-io-list", "AC charging reservation")
    refute has_element?(view, "#hub-io-charge")
    view |> element("#hub-io-up") |> render_click()
    render_click(view, "hub_io", %{"page" => "3"})
    assert has_element?(view, "#hub-io-page", "1/2")

    # The page of the AC Charging Speed: only a speed in steps of 10 %.
    view |> element("#hub-io-charge") |> render_click()
    assert has_element?(view, "#hub-charge option[value='30'][selected]")
    assert has_element?(view, "#hub-charge-state", "It is 30%.")
    assert has_element?(view, "#hub-charge-set[data-confirm]")
    render_submit(view, "maker_charge", %{"item" => id, "value" => "25"})
    render_submit(view, "maker_charge", %{"item" => id, "value" => "x"})
    render_submit(view, "maker_charge", %{"item" => "other", "value" => "20"})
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
    render_submit(view, "maker_charge", %{"item" => id, "value" => "10"})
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
    # Back to the list.
    view |> element("#hub-charge-back") |> render_click()
    assert has_element?(view, "#hub-io-list")
    # A speed out of range is no speed: its row changes on the station.
    hub_stations(view, [f5000(%{"charge" => 120})])
    refute has_element?(view, "#hub-io-charge")
    assert has_element?(view, "#hub-io-list", "AC Charging Speed")
  end

  test "a home hub: a station with a look of its own has the screens in its panel", %{
    conn: conn
  } do
    build = preset()
    garage = Enum.find(build.rooms, &(&1.name == "Garage")).id
    {:ok, build, id} = Build.add_item(build, garage, "power_station")
    {:ok, build} = Build.update_item(build, id, %{"model" => "pecron_e3800lfp"})
    view = open(conn, ~p"/inside?#{[item: id]}", build)
    hub(view, "connected")
    hub_stations(view, [f5000(%{"ac" => "on", "charge" => 30})])
    view |> element("#maker-choice-0") |> render_click()
    # Its model has no touch screen: the screens are in the panel.
    refute has_element?(view, "#station-screen")
    refute has_element?(view, "#maker-screen-note")
    refute has_element?(view, "#item-stage-#{id}[data-screen]")
    assert has_element?(view, "#hub-screens #hub-io-screen #hub-io-page", "1/2")
    assert has_element?(view, "#hub-screens #hub-automation-screen")
  end

  test "a home hub is as a router: its one F5000 shows on the one F5000 of the house", %{
    conn: conn
  } do
    build = preset()
    garage = Enum.find(build.rooms, &(&1.name == "Garage")).id
    {:ok, build, id} = Build.add_item(build, garage, "power_station")
    {:ok, build} = Build.update_item(build, id, %{"model" => "pecron_f5000lfp"})
    view = open(conn, ~p"/inside?#{[item: id]}", build)
    hub(view, "connected")
    hub_stations(view, [f5000(%{"ac" => "on", "problem" => "No link: refused"})])

    # No link: the station of the hub shows at once, with no key to unlink.
    assert has_element?(view, "#maker-auto")
    refute has_element?(view, "#maker-unlink")
    refute has_element?(view, "#maker-choices")
    assert has_element?(view, "#screen-battery", "44%")
    # The hub tells why it cannot read the station.
    assert has_element?(view, "#maker-problem", "No link: refused")
    assert has_element?(view, "#screen-problem", "No link: refused")
    view |> element("#screen-menu") |> render_click()
    view |> element("#screen-menu-hub") |> render_click()
    assert has_element?(view, "#screen-hub-problem", "No link: refused")
    # A switch of the station works as with a link.
    render_click(view, "station_page", %{"page" => "control"})
    view |> element("#screen-switch-ac") |> render_click()
    assert_push_event(view, "maker:control", %{maker: "hub", part: "ac", on: false})

    # Two stations of the same model on the hub: the person links one.
    hub_stations(view, [f5000(), f5000(%{"id" => "AABBCCDDEE02", "name" => "Garage F5000"})])
    refute has_element?(view, "#maker-auto")
    assert has_element?(view, "#screen-link-1", "Link to Garage F5000")
  end

  test "a home hub: the touch screen of a station, on its model", %{conn: conn} do
    {view, id} = station_page(conn)
    hub(view, "connected")
    hub_stations(view, [f5000(%{"ac" => "on", "dc" => "off"})])
    # Before the link, the touch screen offers the stations of the hub.
    assert has_element?(view, "#station-screen[data-page=unlinked]")
    assert has_element?(view, "#item-stage-#{id}[data-screen=tap]")
    assert has_element?(view, "#screen-link-0", "Link to Home F5000")
    view |> element("#screen-link-0") |> render_click()

    # The screen is small on the model, and it takes taps at once. The panel
    # does not repeat its numbers.
    assert has_element?(view, "#item-stage-#{id}[data-screen=tap]")
    assert has_element?(view, "#item-stage-screen-body #station-screen[data-page=home]")
    refute has_element?(view, "#item-stage-screen-body[inert]")
    assert has_element?(view, "#maker-screen-note")
    refute has_element?(view, "#hub-battery")

    # The first home screen, as on the station.
    assert has_element?(view, "#screen-battery", "44%")
    assert has_element?(view, "#screen-volts", "51.2 V")
    assert has_element?(view, "#screen-solar", "401 W")
    assert has_element?(view, "#screen-ac_out", "354 W")
    assert has_element?(view, "#screen-grid", "-")
    assert has_element?(view, "#screen-dc_out", "-")
    assert has_element?(view, "#screen-live", "Live")
    assert has_element?(view, "#screen-pill-ac.is-on")
    assert has_element?(view, "#screen-pill-dc")
    refute has_element?(view, "#screen-pill-dc.is-on")
    # 47 W more in than out: the time until the battery is full.
    assert has_element?(view, "#screen-time", "Full in about")

    # The second home screen, the Control Center: a switch asks first.
    view |> element("#screen-control") |> render_click()
    assert has_element?(view, "#station-screen[data-page=control]")

    assert has_element?(
             view,
             ~s(#screen-switch-ac[aria-checked=true][data-confirm="Turn the AC outlets off?"])
           )

    view |> element("#screen-switch-dc") |> render_click()

    assert_push_event(view, "maker:control", %{
      maker: "hub",
      device: "5037CD3A3B91",
      part: "dc",
      on: true
    })

    assert has_element?(view, "#screen-dc-state", "Home hub turns it on.")
    assert has_element?(view, "#screen-switch-dc[disabled]")
    view |> element("#screen-home") |> render_click()
    assert has_element?(view, "#station-screen[data-page=home]")

    # The Menu, and the page of the home hub.
    view |> element("#screen-menu") |> render_click()
    view |> element("#screen-menu-hub") |> render_click()
    assert has_element?(view, "#screen-hub", "Home F5000")
    assert has_element?(view, "#screen-hub", "Connected")
    # A page that the screen does not have changes nothing.
    render_click(view, "station_page", %{"page" => "x"})
    assert has_element?(view, "#station-screen[data-page=hub]")
    view |> element("#screen-hub-back") |> render_click()
    assert has_element?(view, "#station-screen[data-page=menu]")
    view |> element("#screen-menu-back") |> render_click()
    assert has_element?(view, "#station-screen[data-page=home]")

    # The last numbers, when the hub cannot reach the station.
    hub_stations(view, [f5000(%{"online" => false})])
    assert has_element?(view, "#screen-live", "Last numbers")
  end

  test "the time until a station is empty or full" do
    time = &DIYWeb.StationScreen.time_text/2
    station = %{battery: 50, input: 0, output: 500}
    assert time.(station, 5.12) == "About 5 h 10 min left"
    assert time.(%{station | output: 5000}, 5.12) == "About 30 min left"
    assert time.(%{station | output: 10}, 5.12) == "About 256 h left"
    assert time.(%{station | input: 1000}, 2.0) == "Full in about 2 h"
    assert time.(%{station | input: 502}, 2.0) == ""
    assert time.(%{station | battery: 0}, 2.0) == ""
    assert time.(%{station | battery: nil}, 2.0) == ""
    assert time.(station, nil) == ""
  end

  test "a home hub: the screen Automation of a station", %{conn: conn} do
    {view, _id} = station_page(conn)
    hub(view, "connected")
    hub_stations(view, [f5000(%{"ac" => "on", "charge" => 30})])
    view |> element("#maker-choice-0") |> render_click()
    # The screen Automation is in the Menu of the touch screen.
    view |> element("#screen-menu") |> render_click()
    view |> element("#screen-menu-automation") |> render_click()
    assert has_element?(view, "#station-screen[data-page=automation]")
    assert has_element?(view, "#hub-rules-wait")
    refute has_element?(view, "#hub-rule-new-1")
    # Before the page knows the rules, no rule goes.
    render_click(view, "hub_rule_toggle", %{"id" => "r1"})
    render_click(view, "hub_rule_new", %{"key" => "5037CD3A3B91"})
    refute_push_event(view, "maker:hub_rules", %{})
    refute has_element?(view, "#hub-rule-editor")

    c = fn number, min, max -> %{"when" => number, "min" => min, "max" => max} end

    rules = [
      rule("r1", true, [c.("output", nil, 1300)], [%{"part" => "charge", "value" => 30}], 30),
      rule("r2", true, [c.("output", 1300, 2000)], [%{"part" => "charge", "value" => 20}]),
      rule(
        "r3",
        false,
        [c.("battery", 90, nil), %{"when" => "time", "at" => "21:00", "days" => [1, 5]}],
        [%{"part" => "ac", "value" => 0}, %{"part" => "dc", "value" => 1}]
      ),
      %{
        rule("r4", true, [c.("grid", 10, nil)], [%{"part" => "dc", "value" => 1}])
        | "key" => "AABBCCDDEE01"
      },
      rule("bad1", true, [c.("output", nil, nil)], [%{"part" => "ac", "value" => 1}]),
      rule("bad2", true, [c.("output", 5, 1)], [%{"part" => "ac", "value" => 1}]),
      rule("bad3", true, [c.("x", 5, nil)], [%{"part" => "ac", "value" => 1}]),
      rule("bad4", true, [c.("output", 5, nil)], [%{"part" => "ups", "value" => 1}]),
      rule("bad5", true, [c.("output", 5, nil)], [%{"part" => "ac", "value" => 1}], 9999),
      rule("bad6", true, [], [%{"part" => "ac", "value" => 1}]),
      rule("bad7", true, [%{"when" => "time", "at" => "25:00"}], [%{"part" => "ac", "value" => 1}]),
      rule("bad8", true, [c.("output", 5, nil)], [
        %{"part" => "ac", "value" => 1},
        %{"part" => "ac", "value" => 0}
      ]),
      rule("bad9", true, ["x"], ["y"]),
      %{"id" => "bad10", "key" => "5037CD3A3B91"},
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
    assert has_element?(view, ~s(#hub-rule-list[aria-label="Rules, 2 on"]))
    assert has_element?(view, "#hub-rule-r1", "1#")
    assert has_element?(view, "#hub-rule-r1", "If Power out < 1,300 W")
    assert has_element?(view, "#hub-rule-r1", "AC charging speed 30%")
    assert has_element?(view, "#hub-rule-state-r1", "It sets its tasks now.")
    assert has_element?(view, "#hub-rule-r2", "If Power out 1,300 W to 2,000 W")

    assert has_element?(
             view,
             "#hub-rule-state-r2",
             "Its last change did not work: The station did not change."
           )

    assert has_element?(view, "#hub-rule-r3", "3#")
    assert has_element?(view, "#hub-rule-r3", "If Battery level ≥ 90% AND 21:00 Mon Fri")
    assert has_element?(view, "#hub-rule-r3", "AC off AND DC on")
    assert has_element?(view, "#hub-rule-state-r3", "Off.")
    assert has_element?(view, "#hub-rule-toggle-r3[aria-checked=false]")
    refute has_element?(view, "#hub-rule-r4")
    refute has_element?(view, "[id^=hub-rule-bad]")
    # One empty place of 4: the key +.
    assert has_element?(view, "#hub-rule-new-4")
    refute has_element?(view, "#hub-rule-new-3")

    # The help, and back.
    view |> element("#hub-rules-help") |> render_click()
    assert has_element?(view, "#hub-rules-help-text", "at most 4 rules")
    view |> element("#hub-rules-help-back") |> render_click()
    assert has_element?(view, "#hub-rule-list")

    # A rule goes off: the page sends all the rules of the hub.
    view |> element("#hub-rule-toggle-r1") |> render_click()
    assert_push_event(view, "maker:hub_rules", %{rules: sent})

    assert Enum.map(sent, &{&1.id, &1.on}) == [
             {"r1", false},
             {"r2", true},
             {"r3", false},
             {"r4", true}
           ]

    assert %{
             if: [%{when: "output", min: nil, max: 1300}],
             then: [%{part: "charge", value: 30}],
             for: 30
           } = hd(sent)

    assert %{if: [_battery, %{when: "time", at: "21:00", days: [1, 5]}]} = Enum.at(sent, 2)
    assert has_element?(view, "#hub-rules-status", "The app sends it to the hub.")
    assert has_element?(view, "#hub-rule-toggle-r1[disabled]")
    # While the rules wait, no new list goes, and no rule opens.
    render_click(view, "hub_rule_toggle", %{"id" => "r2"})
    render_click(view, "hub_rule_edit", %{"id" => "r2"})
    refute_push_event(view, "maker:hub_rules", %{})
    refute has_element?(view, "#hub-rule-editor")
    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "rules", "id" => "c20"})
    assert has_element?(view, "#hub-rules-status", "The hub gets it in the next half minute.")

    done = fn id ->
      hub_state(view, %{
        "rules" => rules,
        "setup" => %{"id" => id, "cmd" => "rules", "state" => "done"}
      })
    end

    done.("c20")
    assert has_element?(view, "#hub-rules-status", "The hub runs the new rules.")
    # A different command later: no status of the rules.
    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "link", "id" => "c21"})

    hub_state(view, %{
      "rules" => rules,
      "setup" => %{"id" => "c21", "cmd" => "link", "state" => "done"}
    })

    refute has_element?(view, "#hub-rules-status")
    render_click(view, "hub_rule_toggle", %{"id" => "gone"})
    refute_push_event(view, "maker:hub_rules", %{})

    # The page of a rule: If and Then, as on the station.
    view |> element("#hub-rule-edit-r3") |> render_click()
    assert has_element?(view, "#hub-rule-if", "Battery level ≥ 90%")
    assert has_element?(view, "#hub-rule-if", "21:00 Mon Fri")
    assert has_element?(view, "#hub-rule-if", "AND")
    assert has_element?(view, "#hub-rule-then", "AC off")
    assert has_element?(view, "#hub-rule-delete")
    # The key Back closes it with no change.
    view |> element("#hub-rule-cancel") |> render_click()
    refute has_element?(view, "#hub-rule-editor")

    # A new rule: a condition and a task, then the key ✓.
    view |> element("#hub-rule-new-4") |> render_click()
    assert has_element?(view, "#hub-rule-save[disabled]")
    refute has_element?(view, "#hub-rule-delete")
    view |> element("#hub-rule-if-add") |> render_click()
    assert has_element?(view, "#hub-condition-form")

    for {params, error} <- [
          {%{"when" => "output", "min" => "", "max" => ""},
           "Give a lowest number, a highest number, or both."},
          {%{"when" => "output", "min" => "20", "max" => "10"},
           "The lowest number must be less than the highest."},
          {%{"when" => "output", "min" => "x"},
           "A number of the condition is not a number from 0 to 1,000,000."},
          {%{"when" => "output", "min" => "1", "for" => "5000"},
           "The wait is a whole number of seconds from 0 to 3,600."},
          {%{"when" => "output", "min" => "1", "for" => "x"},
           "The wait is a whole number of seconds from 0 to 3,600."},
          {%{"when" => "time", "at" => "25:00"}, "Give the time of the day, as 21:00."},
          {%{"when" => "other", "min" => "1"}, "The condition is not complete."}
        ] do
      render_submit(view, "hub_rule_condition", params)
      assert has_element?(view, "#hub-rule-error", error)
    end

    # A form sends text. A number that is not text is not complete.
    for params <- [
          %{"when" => "output", "min" => 1},
          %{"when" => "output", "min" => "1", "for" => 1}
        ] do
      render_hook(view, "hub_rule_condition", params)
      assert has_element?(view, "#hub-rule-error", "The condition is not complete.")
    end

    view
    |> element("#hub-condition-form")
    |> render_submit(%{"when" => "output", "min" => "2800", "max" => "", "for" => "15"})

    refute has_element?(view, "#hub-condition-form")
    assert has_element?(view, "#hub-rule-if", "Power out ≥ 2,800 W")
    assert has_element?(view, "#hub-rule-for", "15 seconds")
    view |> element("#hub-rule-if-add") |> render_click()

    view
    |> element("#hub-condition-form")
    |> render_submit(%{"when" => "time", "at" => "06:30", "days" => ["6", "0", "x", "9"]})

    assert has_element?(view, "#hub-rule-if", "06:30 Sun Sat")
    # A condition goes, and comes again.
    view |> element("#hub-rule-if-drop-1") |> render_click()
    refute has_element?(view, "#hub-rule-if", "06:30")
    render_click(view, "hub_rule_drop", %{"kind" => "condition", "index" => "x"})
    render_click(view, "hub_rule_drop", %{})
    view |> element("#hub-rule-if-add") |> render_click()
    view |> element("#hub-condition-form") |> render_submit(%{"when" => "time", "at" => "06:30"})
    assert has_element?(view, "#hub-rule-if", "06:30 every day")
    # Cancel closes the form.
    view |> element("#hub-rule-then-add") |> render_click()
    view |> element("#hub-task-cancel") |> render_click()
    refute has_element?(view, "#hub-task-form")
    view |> element("#hub-rule-then-add") |> render_click()
    view |> element("#hub-task-form") |> render_submit(%{"then" => "charge:0"})
    assert has_element?(view, "#hub-rule-then", "AC charging speed 0%")
    view |> element("#hub-rule-then-add") |> render_click()
    render_submit(view, "hub_rule_task", %{"then" => "charge:20"})
    assert has_element?(view, "#hub-rule-error", "The rule has a task for that part.")

    for then <- ["ac:2", "charge:x", "ups:1", "x"],
        do: render_submit(view, "hub_rule_task", %{"then" => then})

    assert has_element?(view, "#hub-rule-error", "The task is not complete.")
    render_click(view, "hub_rule_adding", %{"kind" => "other"})
    view |> element("#hub-rule-save") |> render_click()
    assert_push_event(view, "maker:hub_rules", %{rules: sent})
    new = List.last(sent)
    assert %{key: "5037CD3A3B91", on: true, for: 15, tz: nil} = new

    assert new.if == [
             %{when: "output", min: 2800.0, max: nil},
             %{when: "time", at: "06:30", days: []}
           ]

    assert new.then == [%{part: "charge", value: 0}]
    assert new.id =~ ~r/\Ar[0-9a-f]{12}\z/
    refute has_element?(view, "#hub-rule-editor")
    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "rules", "id" => "c23"})
    done.("c23")

    # A rule that changes: the same id, in its place. Reset empties it.
    view |> element("#hub-rule-edit-r2") |> render_click()
    view |> element("#hub-rule-reset") |> render_click()
    refute has_element?(view, "#hub-rule-if", "Power out")
    assert has_element?(view, "#hub-rule-save[disabled]")
    render_click(view, "hub_rule_save", %{})
    assert has_element?(view, "#hub-rule-error", "A rule needs a condition and a task.")
    view |> element("#hub-rule-if-add") |> render_click()
    view |> element("#hub-condition-form") |> render_submit(%{"when" => "battery", "max" => "15"})
    view |> element("#hub-rule-then-add") |> render_click()
    view |> element("#hub-task-form") |> render_submit(%{"then" => "ac:0"})
    view |> element("#hub-rule-then-drop-0") |> render_click()
    view |> element("#hub-rule-then-add") |> render_click()
    view |> element("#hub-task-form") |> render_submit(%{"then" => "ac:0"})
    view |> element("#hub-rule-save") |> render_click()
    assert_push_event(view, "maker:hub_rules", %{rules: sent})
    assert Enum.map(sent, & &1.id) == ["r1", "r2", "r3", "r4"]

    assert %{if: [%{when: "battery", max: 15.0}], then: [%{part: "ac", value: 0}]} =
             Enum.at(sent, 1)

    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "rules", "id" => "c24"})

    hub_state(view, %{
      "rules" => rules,
      "setup" => %{"id" => "c24", "cmd" => "rules", "state" => "failed", "error" => "Not taken."}
    })

    assert has_element?(view, "#hub-rules-status", "Not taken.")

    # A rule goes.
    view |> element("#hub-rule-edit-r2") |> render_click()
    view |> element("#hub-rule-delete") |> render_click()
    assert_push_event(view, "maker:hub_rules", %{rules: sent})
    assert Enum.map(sent, & &1.id) == ["r1", "r3", "r4"]
    # While the rules wait, a rule that opens cannot go or be saved.
    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "rules", "id" => "c25"})
    done.("c25")
    view |> element("#hub-rule-edit-r2") |> render_click()
    render_hook(view, "maker:command_start", %{"maker" => "hub", "cmd" => "link"})
    render_click(view, "hub_rule_delete", %{})
    render_click(view, "hub_rule_save", %{})
    refute_push_event(view, "maker:hub_rules", %{})
    render_hook(view, "maker:command_done", %{"maker" => "hub", "cmd" => "link", "id" => "c26"})
    done.("c26")
    render_click(view, "hub_rule_cancel", %{})

    # With no rule that opens, the events of a rule do nothing.
    for event <- ~w(hub_rule_reset hub_rule_save hub_rule_delete hub_rule_task),
        do: render_click(view, event, %{})

    render_click(view, "hub_rule_edit", %{"id" => "gone"})
    render_click(view, "hub_rule_other", %{})
    refute has_element?(view, "#hub-rule-editor")

    # At most 4 conditions and 4 tasks.
    view |> element("#hub-rule-new-4") |> render_click()

    for n <- 1..4,
        do: render_submit(view, "hub_rule_condition", %{"when" => "battery", "min" => "#{n}"})

    for then <- ~w(ac:1 dc:1 charge:10),
        do: render_submit(view, "hub_rule_task", %{"then" => then})

    assert has_element?(view, "#hub-rule-if-add[disabled]")
    assert has_element?(view, "#hub-rule-then-add[disabled]")
    render_submit(view, "hub_rule_condition", %{"when" => "battery", "min" => "9"})
    assert has_element?(view, "#hub-rule-error", "A rule has at most 4 conditions.")
    render_submit(view, "hub_rule_task", %{"then" => "dc:0"})
    assert has_element?(view, "#hub-rule-error", "The rule has a task for that part.")
    render_click(view, "hub_rule_cancel", %{})

    # A station with 4 rules has no key +. A station that the hub does not
    # read gets no rule.
    four =
      for n <- 1..4,
          do: rule("m#{n}", true, [c.("output", n, nil)], [%{"part" => "dc", "value" => 1}])

    hub_state(view, %{
      "rules" => four,
      "setup" => %{"id" => "c26", "cmd" => "rules", "state" => "done"}
    })

    refute has_element?(view, "#hub-rule-new-4")
    render_click(view, "hub_rule_new", %{"key" => "5037CD3A3B91"})
    render_click(view, "hub_rule_new", %{"key" => "AABBCCDDEE09"})
    refute has_element?(view, "#hub-rule-editor")

    # A rule state with other errors, and a rule that made a change. The
    # hub tells its last command in each state.
    last = %{"id" => "c26", "cmd" => "rules", "state" => "done"}

    hub_state(view, %{
      "setup" => last,
      "rules" => Enum.take(rules, 3),
      "rule_states" => [
        %{"id" => "r1", "error" => "busy"},
        %{"id" => "r2", "changed" => 5},
        %{"id" => "r3", "error" => "nopart"}
      ]
    })

    assert has_element?(view, "#hub-rule-state-r1", "The home hub cannot reach the station now.")
    assert has_element?(view, "#hub-rule-state-r2", "It made a change before. It waits now.")

    hub_state(view, %{
      "setup" => last,
      "rules" => [%{Enum.at(rules, 2) | "on" => true}],
      "rule_states" => [%{"id" => "r3", "error" => "nopart"}]
    })

    assert has_element?(view, "#hub-rule-state-r3", "Home hub did not do it.")

    hub_state(view, %{
      "setup" => last,
      "rules" => [%{Enum.at(rules, 2) | "on" => true}],
      "rule_states" => "x"
    })

    assert has_element?(view, "#hub-rule-state-r3", "It waits.")
    hub_state(view, %{"setup" => last, "rules" => "x"})
    assert has_element?(view, "#hub-rule-list")
    refute has_element?(view, "[id^=hub-rule-r]")

    # A rule that opens, then a disconnect: the page forgets it.
    view |> element("#hub-rule-new-1") |> render_click()
    hub(view, "none")
    hub(view, "connected")
    hub_stations(view, [f5000(%{"ac" => "on"})])
    refute has_element?(view, "#hub-rule-editor")
    refute has_element?(view, "#hub-rule-error")
  end

  # A rule of a hub for the F5000LFP of f5000/1.
  defp rule(id, on, conditions, tasks, wait \\ 0) do
    %{
      "id" => id,
      "key" => "5037CD3A3B91",
      "on" => on,
      "if" => conditions,
      "then" => tasks,
      "for" => wait
    }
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
