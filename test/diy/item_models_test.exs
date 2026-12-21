defmodule DIY.ItemModelsTest do
  use ExUnit.Case, async: true

  alias DIY.{Build, Catalog, House, Layout, Van}

  # A house with a camper van, and an item of a type in a zone of the van.
  defp item(type, place) do
    {house, rooms, items} =
      House.preset(%{size: 1800, year: 2005, floors: 1, heat: "gas", lot: nil})

    {:ok, build} = Build.choose_door(Build.new(), "my_house")
    build = Build.put_house(build, house, rooms, items)
    drive = Enum.find(build.rooms, &(&1.name == "Driveway")).id
    {:ok, build, van} = Build.add_item(build, drive, "camper_van")
    zone = Build.zone(build, van, place)
    {:ok, build, id} = Build.add_item(build, zone.id, type)
    {build, id}
  end

  defp get(build, id), do: elem(Build.item(build, id), 1)

  test "each model has a name, numbers of its kind, a size and a source" do
    for type <- Catalog.model_types(),
        {key, name, numbers, {w, d, h}, source} <- Catalog.item_models(type) do
      assert key =~ ~r/^[a-z0-9_]+$/ and name != "" and source != ""
      assert {:ok, _params} = Catalog.params(type, Map.put(numbers, "model", key))
      assert Enum.all?([w, d, h], &(is_integer(&1) and &1 > 0))
    end

    assert Catalog.item_models("stove") == []
    assert Catalog.item_model(%{type: "stove", params: %{}}) == nil
  end

  test "a model gives its numbers, its size and its name" do
    {build, id} = item("van_fridge", :galley)
    fridge = get(build, id)
    assert fridge.params["model"] == "other"
    assert Catalog.name(fridge) == "12 V fridge"
    assert Catalog.text_name(fridge) == "12 V fridge"
    assert Layout.size(fridge) == Catalog.size("van_fridge")

    {:ok, build} = Build.update_item(build, id, %{"model" => "glacier_38"})
    fridge = get(build, id)
    assert fridge.params["weight"] == 51
    assert Catalog.name(fridge) == "EcoFlow Glacier, 38 L"
    # A model is a proper name: it stays in a sentence.
    assert Catalog.text_name(fridge) == "EcoFlow Glacier, 38 L"
    assert Layout.size(fridge) == {15, 31, 18}

    # A size that the person gives stays until the model changes.
    {:ok, build} = Build.size_item(build, id, %{w: 16, d: 33, h: 18})
    {:ok, build} = Build.update_item(build, id, %{"weight" => "53"})
    assert Layout.size(get(build, id)) == {16, 33, 18}
    assert get(build, id).params["weight"] == 53

    # Another fridge keeps the numbers, and gets the typical size.
    {:ok, build} = Build.update_item(build, id, %{"model" => "other"})
    fridge = get(build, id)
    assert fridge.params["weight"] == 53
    assert Layout.size(fridge) == Catalog.size("van_fridge")
  end

  test "the new kinds of a van start with their model" do
    {build, id} = item("van_toilet", :bed)
    assert Catalog.name(get(build, id)) == "Nature's Head"
    assert Layout.size(get(build, id)) == {19, 21, 21}

    {build, id} = item("scooter", :bed)
    assert Layout.size(get(build, id)) == {19, 46, 21}

    # An e-bike has no models: the person gives its size.
    {build, id} = item("ebike", :bed)
    assert Catalog.text_name(get(build, id)) == "e-bike"
    assert Layout.size(get(build, id)) == {27, 68, 43}
  end

  test "the air conditioner cools in the warm months, and heats in the others" do
    {build, id} = item("van_ac", :living)
    ac = get(build, id)
    assert Catalog.name(ac) == "EcoFlow WAVE 3"
    # 690 W for 6 h in July, 645 W for 6 h in January.
    assert Van.wh_day(ac, 7) == 690 * 6.0
    assert Van.wh_day(ac, 1) == 645 * 6.0
  end

  test "a bed with room for gear is high, across the van, and has its own look" do
    {build, id} = item("bed_platform", :bed)
    bed = get(build, id)
    assert bed.params["base"] == "drawers"
    assert Layout.size(bed) == Catalog.size("bed_platform")
    assert DIYWeb.Icon.Shapes.look(bed) == "bed_platform"

    {:ok, build} = Build.update_item(build, id, %{"base" => "open"})
    bed = get(build, id)
    assert Layout.size(bed) == {70, 60, 40}
    assert DIYWeb.Icon.Shapes.look(bed) == {"bed_platform", "open"}

    # The model of the look has the size of the bed.
    {{x0, y0, z0}, {x1, y1, z1}} =
      DIYWeb.Icon.Shapes.bounds(DIYWeb.Icon.Shapes.model({"bed_platform", "open"}))

    for {model, inches} <- [{x1 - x0, 70}, {y1 - y0, 60}, {z1 - z0, 40}],
        do: assert(abs(model / (inches * 0.0254) - 1) <= 0.05)
  end

  test "the roof rack, and the panels that go on it" do
    {build, rack} = item("roof_rack", :van_roof)
    roof = elem(Build.room(build, get(build, rack).room), 1)
    # The rack goes at the middle across, 11 in from the back of the roof.
    assert Layout.size(get(build, rack)) == {60, 112, 3}
    assert get(build, rack).at == %{x: div(roof.plan.w - 60, 2), y: 11}

    {:ok, build} = Build.update_item(build, rack, %{"length" => "60"})
    assert Layout.size(get(build, rack)) == {60, 60, 3}
    at = get(build, rack).at

    # Three decks of 18 by 32 in go on the rack (60 by 60 in), side by
    # side. The fourth has no room on it: it goes to a free place of the
    # roof, and the rack is not in its way.
    {build, decks} =
      Enum.reduce(1..4, {build, []}, fn _k, {build, ids} ->
        {:ok, build, id} = Build.add_item(build, roof.id, "roof_deck")
        {build, ids ++ [id]}
      end)

    places = Enum.map(decks, &get(build, &1).at)

    for place <- Enum.take(places, 3) do
      assert place.x >= at.x and place.x + 18 <= at.x + 60
      assert place.y >= at.y and place.y + 32 <= at.y + 60
    end

    last = List.last(places)
    refute last.x >= at.x and last.x + 18 <= at.x + 60 and last.y + 32 <= at.y + 60
  end

  test "an item on the roof of a van is on the rack: 3 in over the roof" do
    assert Catalog.lift("van_solar") == 3
    assert Catalog.lift("roof_deck") == 3
    {build, id} = item("roof_deck", :van_roof)
    assert Catalog.name(get(build, id)) == "Flatline deck, 31.6 by 17.75 in"
  end
end
