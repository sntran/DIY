defmodule DIYWeb.VanLiveTest do
  use DIYWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias DIY.{Build, House, Stubs}

  setup do
    Stubs.weather()
    Stubs.market()
    :ok
  end

  defp open(conn, path, build) do
    {:ok, view, _html} = live(conn, path)
    render_hook(view, "device:restore", %{"text" => Build.to_json(build), "stamp" => build.stamp})
    settle(view)
    view
  end

  defp house do
    {house, rooms, items} =
      House.preset(%{size: 1800, year: 2005, floors: 2, heat: "gas", lot: nil})

    {:ok, build} = Build.choose_door(Build.new(), "my_house")
    {:ok, build} = Build.set_zip(build, "75070")
    Build.put_house(build, house, rooms, items)
  end

  defp room(build, name), do: Enum.find(build.rooms, &(&1.name == name)).id
  defp build(view), do: :sys.get_state(view.pid).socket.assigns.build

  defp with_van(build \\ house()) do
    {:ok, build, van} = Build.add_item(build, room(build, "Driveway"), "camper_van")
    {build, van}
  end

  defp add(build, van, zone, type, params \\ %{}) do
    zone = Build.zone(build, van, zone)
    {:ok, build, id} = Build.add_item(build, zone.id, type)
    {:ok, build} = Build.update_item(build, id, params)
    {build, id}
  end

  # The bar at the bottom of the page: the parts of the build.
  @bar "nav[aria-label='The parts of your build']"

  test "no van: the page says how to add one, and the nav has no van", %{conn: conn} do
    view = open(conn, ~p"/van", house())
    assert has_element?(view, "#no-van")
    refute has_element?(view, "#{@bar} a", "Van")
    refute has_element?(view, "#van-back")
  end

  test "a van in the driveway opens its own build", %{conn: conn} do
    build = house()
    view = open(conn, ~p"/inside?add=#{room(build, "Driveway")}", build)
    view |> element("#add-camper_van") |> render_click()
    [van] = DIY.Van.vans(build(view))
    assert_patch(view, ~p"/inside?item=#{van.id}")

    # The model comes first. The numbers of the van show on a tap, or with
    # an error.
    assert has_element?(view, "#van-numbers-more:not([open]) summary", "The numbers of the van")
    render_change(view, "item", %{"item_id" => van.id, "item" => %{"gvwr" => "x"}})
    assert has_element?(view, "#van-numbers-more[open]")

    # A van is a part of the house: the bar has no part Van. The sheet of
    # the van opens it, and the part Rooms stays the current part.
    refute has_element?(view, "#{@bar} a", "Van")
    view |> element("#open-van") |> render_click()
    assert_patch(view, ~p"/van?id=#{van.id}")
    refute has_element?(view, "#{@bar} a", "Van")
    assert has_element?(view, "#{@bar} a.dock-active[aria-current=true]", "Rooms")

    # The link at the top goes back to the van in the rooms.
    view |> element("#van-back") |> render_click()
    assert_patch(view, ~p"/inside?item=#{van.id}")
    assert has_element?(view, "#{@bar} a.dock-active[aria-current=page]", "Rooms")
    view |> element("#open-van") |> render_click()
    assert_patch(view, ~p"/van?id=#{van.id}")

    # With two vans, the link at the top goes back to the van of the page.
    {:ok, two, other} = Build.add_item(build(view), room(build(view), "Driveway"), "camper_van")
    view = open(conn, ~p"/van?#{[id: other]}", two)
    assert has_element?(view, "#van-back[href='/inside?item=#{other}']", "The van in the rooms")
    view = open(conn, ~p"/van?#{[id: van.id]}", two)
    assert has_element?(view, "#van-weight")
    assert has_element?(view, "#van-power")
    assert has_element?(view, "#van-list h3", "Galley")
    assert has_element?(view, "#plan-svg [data-room]")
    assert render(view) =~ "Ram ProMaster 2500, 159 in, high roof"
    assert render(view) =~ "These numbers are typical of the model"
    assert has_element?(view, "#weight-total", "of 8,900 lb")

    # The van does not change the bill of the house: the list of the
    # items of the bill does not have it.
    render_patch(view, ~p"/estimate")
    assert has_element?(view, "#items")
    refute has_element?(view, "#items", "Camper van")
  end

  test "the seats of a passenger van: a layout, a row, and out of the van", %{conn: conn} do
    {build, van} = with_van()
    view = open(conn, ~p"/van?id=#{van}", build)
    # A cargo van has no seats in the back.
    refute has_element?(view, "#van-seats")

    render_change(view, "item", %{
      "item_id" => van,
      "item" => %{"model" => "transit_148_passenger"}
    })

    assert has_element?(view, "#van-seat-count", "12")
    assert has_element?(view, "#van-layout-12[aria-pressed=true]")

    view |> element("#van-layout-5") |> render_click()
    assert has_element?(view, "#van-seat-count", "5")

    # A seat goes to a row with room. A full row does not take it.
    view |> element("#van-seat-bench36 button[phx-value-row='3']") |> render_click()
    assert has_element?(view, "#van-seat-count", "7")
    assert has_element?(view, "#van-seat-bench31d button[phx-value-row='2'][disabled]")
    render_click(view, "van_seat", %{"van" => van, "seat" => "bench31d", "row" => "2"})
    assert has_element?(view, "#van-seat-count", "7")
    assert has_element?(view, "#van-layout-12[aria-pressed=false]")

    # A seat goes out of the van.
    view |> element("#van-seat-bench36 button[phx-value-row='out']") |> render_click()
    assert has_element?(view, "#van-seat-count", "5")

    assert build(view)
           |> Build.item(van)
           |> elem(1)
           |> Map.fetch!(:params)
           |> Map.fetch!("seat_bench36") == "out"

    # The panel of the van does not show the rows of the seats.
    render_patch(view, ~p"/van?id=#{van}&item=#{van}")
    assert has_element?(view, "input[name='item[model]']")
    refute has_element?(view, "input[name='item[seat_bench3]']")

    # A layout or a seat that the app does not know changes nothing.
    render_click(view, "van_layout", %{"van" => van, "count" => "7"})
    render_click(view, "van_seat", %{"van" => van, "seat" => "sofa", "row" => "2"})
    render_click(view, "van_seat", %{"van" => "nope", "seat" => "bench3", "row" => "2"})
    assert has_element?(view, "#van-seat-count", "5")
  end

  test "an item of a model: its numbers, its size and its source", %{conn: conn} do
    {build, van} = with_van()
    {build, fridge} = add(build, van, :galley, "van_fridge")
    view = open(conn, ~p"/van?id=#{van}&item=#{fridge}", build)

    render_change(view, "item", %{"item_id" => fridge, "item" => %{"model" => "glacier_38"}})
    assert has_element?(view, "#item-said", "EcoFlow Glacier, 38 L: 15 by 31 by 18 in.")
    assert has_element?(view, "#station-source summary", "Where the numbers come from")
    assert has_element?(view, "#station-source", "Wild Oak Trail")
    assert has_element?(view, "#size-help", "These are the sizes of the model.")
    refute has_element?(view, "#use-model")

    render_change(view, "item", %{"item_id" => fridge, "item" => %{"model" => "other"}})
    assert has_element?(view, "#item-said", "12 V fridge: the numbers stay")
    refute has_element?(view, "#station-source")
  end

  test "the side view: the height of each item, and the items on the roof", %{conn: conn} do
    {build, van} = with_van()
    {build, bed} = add(build, van, :bed, "bed_platform", %{"base" => "open"})
    {build, scooter} = add(build, van, :bed, "scooter")
    {build, _fan} = add(build, van, :van_roof, "van_fan")
    view = open(conn, ~p"/van?id=#{van}", build)

    assert has_element?(view, "#van-side-#{bed}")
    assert has_element?(view, "#van-side-#{scooter}")
    # The list gives the top of each item over the floor. An item on the
    # roof starts at the roof (76 in in this van).
    assert has_element?(view, "#van-side-list li", "Bed and mattress")
    assert has_element?(view, "#van-side-list li", "40 in")
    assert has_element?(view, "#van-side-list li", "Segway Ninebot Max G30P")
    assert has_element?(view, "#van-side-list li", "Roof fan")
    assert has_element?(view, "#van-side-list li span[aria-label='76 to 81 in over the floor']")
    # The fan is 5 in over the roof: the van is 5 in higher.
    assert has_element?(view, "#van-side-top", "8 ft 11 in over the ground")
  end

  test "the items of the zones, their numbers, and the safety notes", %{conn: conn} do
    {build, van} = with_van()
    galley = Build.zone(build, van, :galley)
    view = open(conn, ~p"/van?#{[id: van, add: galley.id]}", build)
    assert has_element?(view, "#add-sheet", "Add to Galley")
    view |> element("#add-stove") |> render_click()
    [{_zone, stove}] = DIY.Van.items(build(view), van)
    assert_patch(view, ~p"/van?#{[id: van, item: stove.id]}")
    assert has_element?(view, "#item-stage", "Stove")
    assert has_element?(view, "#item-stage", "the safety notes of the van")
    assert has_element?(view, "#van-notes", "carbon monoxide")
    assert has_element?(view, "#van-notes", "heavier than air")

    # A change of the numbers, and the check of the numbers.
    view
    |> form("#item-form", %{"item_id" => stove.id, "item" => %{"fuel" => "induction"}})
    |> render_change()

    assert has_element?(view, "#van-notes", "needs an inverter or a power station")
    refute has_element?(view, "#van-notes", "carbon monoxide")

    # A number out of its range: the sheet tells the range.
    view
    |> form("#item-form", %{"item_id" => stove.id, "item" => %{"watts" => "-1"}})
    |> render_change()

    assert has_element?(view, "#item-stage", "Give a number from 0 to 5000.")

    # A battery with no fuse.
    bay = Build.zone(build(view), van, :bay)
    render_click(view, "add_item", %{"room" => bay.id, "type" => "van_battery"})
    assert has_element?(view, "#van-notes", "Battery 1 (200 Ah, 12 V) has no fuse")
    assert render(view) =~ "The batteries keep 2,160 Wh."

    # The item goes: the page shows the van again.
    view |> element("#van-item-#{stove.id}") |> render_click()
    view |> element("#delete-item") |> render_click()
    assert_patch(view, ~p"/van?#{[id: van]}")
    refute Enum.any?(build(view).items, &(&1.id == stove.id))

    # An item that is not in the van, and a zone of no van: no sheet.
    render_patch(view, ~p"/van?#{[id: van, item: "i999", add: "r999"]}")
    refute has_element?(view, "#item-stage")
    refute has_element?(view, "#add-sheet")
  end

  test "the numbers of the van, and the numbers of its model", %{conn: conn} do
    {build, van} = with_van()
    view = open(conn, ~p"/van?#{[id: van]}", build)
    view |> element("#van-numbers") |> render_click()
    assert has_element?(view, "#item-stage", "Camper van")

    view
    |> form("#item-form", %{"item_id" => van, "item" => %{"model" => "transit_148"}})
    |> render_change()

    view |> element("#use-model") |> render_click()
    assert render(view) =~ "Ford Transit 250"
    assert render(view) =~ "The app does not know the rating of an axle of this model"
    view |> element("#item-stage button", "They are right") |> render_click()
    refute render(view) =~ "These numbers are typical of the model"
  end

  test "the budgets: over the weight, and the days off the grid", %{conn: conn} do
    {build, van} = with_van()
    {build, _} = add(build, van, :bed, "storage", %{"weight" => "3000"})
    {build, _} = add(build, van, :bed, "storage", %{"weight" => "1000"})
    {build, _} = add(build, van, :galley, "van_fridge")
    view = open(conn, ~p"/van?#{[id: van]}", build)
    assert has_element?(view, "#weight-total", "over")
    assert has_element?(view, "#weight-rear", "over")
    assert render(view) =~ "more than the van can take"
    assert render(view) =~ "The van has no battery yet."
    refute render(view) =~ "keep 0 Wh"

    {build, _} = add(build, van, :bay, "van_battery", %{"ah" => "100", "fused" => "true"})

    # The sheet of the fridge: more in July, its label in January, and the
    # temperature of each month (the weather of Plano).
    fridge = Enum.find(build.items, &(&1.type == "van_fridge"))
    view = open(conn, ~p"/van?#{[id: van, item: fridge.id]}", build)
    settle(view)

    assert has_element?(view, "#part-cost .stage-year", "499 Wh in a day of July (86 °F)")
    assert has_element?(view, "#part-cost .stage-year", "400 Wh in a day of January (42 °F)")

    assert has_element?(view, "#van-list", "499 Wh in a day of July")

    view = open(conn, ~p"/van?#{[id: van]}", build)

    # With no sun and no engine, the hot months give the fewest days: the
    # fridge uses more.
    assert render(view) =~
             ~r/Off the grid: \d+\.\d days in (July|August)\. No month gives fewer days\./

    # Lights in place of the fridge: each month gives the same days.
    fridge = Enum.find(build.items, &(&1.type == "van_fridge"))
    {:ok, lit} = Build.delete_item(build, fridge.id)
    {lit, _} = add(lit, van, :living, "van_lights")

    assert render(open(conn, ~p"/van?#{[id: van]}", lit)) =~
             ~r/Off the grid: \d+\.\d days, in any month of the year\./

    # The person drives 1 hour in one day, but the van has no alternator
    # charger: the page tells why the engine gives no power. With a
    # charger, or with no drive, it does not.
    assert has_element?(view, "#van-no-engine", "You drive 1 h in one day")
    assert has_element?(view, "#van-no-engine", "Or add a second alternator in the engine bay.")
    assert has_element?(view, "#van-months td", "Jan")
    {charged, _} = add(build, van, :bay, "dc_charger")
    refute has_element?(open(conn, ~p"/van?#{[id: van]}", charged), "#van-no-engine")
    {second, _} = add(build, van, :engine, "second_alternator")
    refute has_element?(open(conn, ~p"/van?#{[id: van]}", second), "#van-no-engine")
    {:ok, parked} = Build.update_item(build, van, %{"drive_hours" => "0"})
    refute has_element?(open(conn, ~p"/van?#{[id: van]}", parked), "#van-no-engine")

    {large, _} = add(build, van, :bay, "van_battery", %{"ah" => "2000", "fused" => "true"})
    assert render(open(conn, ~p"/van?#{[id: van]}", large)) =~ "30 days or more"

    {sunny, _} = add(build, van, :van_roof, "van_solar", %{"watts" => "2000"})
    assert render(open(conn, ~p"/van?#{[id: van]}", sunny)) =~ "no limit off the grid"

    # A small panel: the month with the least sun gives the fewest days.
    {some_sun, _} = add(build, van, :van_roof, "van_solar", %{"watts" => "50"})

    assert render(open(conn, ~p"/van?#{[id: van]}", some_sun)) =~
             ~r/Off the grid: \d+\.\d days in [A-Z][a-z]+\. No month gives fewer days\./

    # With no weather, no power budget. (A ZIP code that no other test
    # uses: the app keeps the weather of each place.)
    Stubs.weather(503)
    {:ok, far} = Build.set_zip(build, "59801")
    view = open(conn, ~p"/van?#{[id: van]}", far)
    assert render(view) =~ "The power shows when the app has the weather of your place."
  end

  test "a station goes from the house to the van, and back", %{conn: conn} do
    {build, van} = with_van()
    {:ok, build, station} = Build.add_item(build, room(build, "Laundry"), "power_station")
    view = open(conn, ~p"/van?#{[id: van]}", build)
    assert has_element?(view, "#van-stations", "at home")

    view |> element("#van-stations button", "Take it in this van") |> render_click()
    assert has_element?(view, "#van-stations", "in this van")
    assert has_element?(view, "#van-list", "Power station")
    assert render(view) =~ "The batteries keep 1,900 Wh."

    # The house shows it as away, in its room and on the page Power.
    render_patch(view, ~p"/inside")
    assert has_element?(view, "#away-#{station}", "in the van now")
    render_patch(view, ~p"/power")
    assert has_element?(view, "#power-away", "Power station (2 kWh) is in the van now")
    view |> element("#power-away a", "Open the van") |> render_click()
    assert_patch(view, ~p"/van?#{[id: van]}")
    render_patch(view, ~p"/van?#{[id: van, item: station]}")
    view |> element("#item-stage button", "Bring it home") |> render_click()
    assert has_element?(view, "#van-stations", "at home")

    # Two vans: each has its link, and a station in the other van.
    {build, other} = with_van(build(view))
    {:ok, build} = Build.take_to_van(build, station, other)
    view = open(conn, ~p"/van?#{[id: van]}", build)
    assert has_element?(view, "nav[aria-label='The vans'] a", "Van 2")
    assert has_element?(view, "#van-stations", "in another van")
    view |> element("#van-stations button", "Bring it home") |> render_click()
    assert %{at_home: [_], away: []} = DIY.Van.stations(build(view))
  end

  test "the main panel of the house does not feed the van", %{conn: conn} do
    build = house()
    {:ok, build, _} = Build.add_item(build, room(build, "Roof"), "solar_panels")
    feeds = &Regex.run(~r/The main panel feeds (\d+) items/, render(open(conn, ~p"/power", &1)))
    {with_van, van} = with_van(build)
    {with_van, _} = add(with_van, van, :galley, "van_fridge")
    assert [_, n] = feeds.(build)
    assert [_, ^n] = feeds.(with_van)
  end

  test "the notes of a heater and of a small inverter, and an empty weight that is too large",
       %{conn: conn} do
    {build, van} = with_van()
    {build, _} = add(build, van, :bay, "diesel_heater")
    {build, _} = add(build, van, :galley, "stove", %{"fuel" => "induction", "watts" => "1800"})
    {build, _} = add(build, van, :bay, "inverter", %{"watts" => "300"})
    {:ok, build} = Build.update_item(build, van, %{"front_empty" => "9000"})
    view = open(conn, ~p"/van?#{[id: van]}", build)
    assert has_element?(view, "#van-notes", "takes its air from outside the van")

    assert has_element?(
             view,
             "#van-notes",
             "need 1,800 W, and the inverters and the stations give 300 W"
           )

    assert has_element?(view, "#van-weight", "is not less than the rating")
    refute has_element?(view, "#van-weight", "The van can take")

    # An alternator charger under the hood that is not made for the heat.
    {hot, _} = add(build, van, :engine, "dc_charger", %{"amps" => "40"})

    assert has_element?(
             open(conn, ~p"/van?#{[id: van]}", hot),
             "#van-notes",
             "The alternator charger of 40 A is in the engine bay, but it is not made for it."
           )

    # A number of the label: the user checked the numbers.
    refute render(view) =~ "These numbers are typical of the model"
  end

  test "the numbers of another van, and the source of the numbers of a model", %{conn: conn} do
    {build, van} = with_van()
    view = open(conn, ~p"/van?#{[id: van, item: van]}", build)
    assert has_element?(view, "#van-sources #van-source", "Autopadre")
    # The key "The numbers of the van" of the page opens them at once.
    assert has_element?(view, "#van-numbers-more[open]")
    assert has_element?(view, "#item-stage", "typical of the model")

    view
    |> form("#item-form", %{"item_id" => van, "item" => %{"model" => "other"}})
    |> render_change()

    refute has_element?(view, "#use-model")
    refute has_element?(view, "#van-source")
    assert render(view) =~ "The app does not have the numbers of this van: the numbers now are"
  end

  test "the page of the rooms shows the features of a van only with a van", %{conn: conn} do
    build = house()
    {:ok, build, station} = Build.add_item(build, room(build, "Laundry"), "power_station")
    view = open(conn, ~p"/inside?item=#{station}", build)
    refute has_element?(view, "#item-stage", "the weight budget of the van")
    refute has_element?(view, "#item-form input[name='item[weight]']")

    {build, van} = with_van(build)
    view = open(conn, ~p"/inside?item=#{station}", build)
    assert has_element?(view, "#item-stage", "the weight budget of the van")
    assert has_element?(view, "#item-form input[name='item[weight]']")

    # The van itself: no station runs it, and its numbers are of its model.
    render_patch(view, ~p"/inside?item=#{van}")
    refute has_element?(view, "#flags-form input[name=backup]")
    assert has_element?(view, "#item-stage", "typical of the model")
  end

  test "a station in the van: the page Power of the house tells it", %{conn: conn} do
    {build, van} = with_van()
    {:ok, build, station} = Build.add_item(build, room(build, "Laundry"), "power_station")
    {:ok, build} = Build.take_to_van(build, station, van)
    view = open(conn, ~p"/power", build)
    assert has_element?(view, "#{@bar} a", "Power")
    assert has_element?(view, "#power-away", "is in the van now")
    refute has_element?(view, "#no-equipment")

    # The buttons tell which station.
    render_patch(view, ~p"/van?#{[id: van]}")

    assert has_element?(
             view,
             "#van-stations button[aria-label='Bring it home: Power station (2 kWh)']"
           )

    # A station of the van does not show the page Power.
    {own, other} = with_van()
    {:ok, own, _} = Build.add_item(own, Build.zone(own, other, :bay).id, "power_station")
    refute has_element?(open(conn, ~p"/", own), "#{@bar} a", "Power")
  end

  test "an item of a van does not open on the page of the rooms", %{conn: conn} do
    {build, van} = with_van()
    {build, fridge} = add(build, van, :galley, "van_fridge")
    view = open(conn, ~p"/inside?item=#{fridge}", build)
    refute has_element?(view, "#item-stage")

    # The item of a house goes back to the rooms after its removal.
    kitchen = Enum.find(build.items, &(&1.type == "fridge"))
    render_patch(view, ~p"/inside?item=#{kitchen.id}")
    view |> element("#delete-item") |> render_click()
    assert_patch(view, ~p"/inside")
    assert render_click(view, "delete_item", %{"id" => "i999"})
  end
end
