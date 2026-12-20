defmodule DIYWeb.VanSceneTest do
  use ExUnit.Case, async: true

  alias DIY.{Build, House}
  alias DIYWeb.VanScene

  defp van(model) do
    {house, rooms, items} =
      House.preset(%{size: 1800, year: 2005, floors: 1, heat: "gas", lot: nil})

    {:ok, build} = Build.choose_door(Build.new(), "my_house")
    build = Build.put_house(build, house, rooms, items)
    drive = Enum.find(build.rooms, &(&1.name == "Driveway")).id
    {:ok, build, van} = Build.add_item(build, drive, "camper_van")
    {:ok, build} = Build.update_item(build, van, %{"model" => model})
    {build, van}
  end

  defp scene(build, van), do: VanScene.scene(build, elem(Build.item(build, van), 1))

  test "a Transit has the model of World, and its zones with their plans" do
    {build, van} = van("transit_148_passenger")
    scene = scene(build, van)

    assert scene.van.world == "/scene/models/ford_transit_148_camper.gltf.json"
    assert %{width: 70, length: 142, height: 77, cab: 36} = scene.van
    places = Enum.map(scene.zones, & &1.place)
    assert :living in places and :van_roof in places
    refute :shell in places
    assert scene.items == []
    # The scene goes to the page as JSON.
    assert {:ok, _text} = Jason.encode(scene)
  end

  test "a van with no model of World has none" do
    {build, van} = van("sprinter_144")
    assert scene(build, van).van.world == nil
  end

  test "each item: its place on the level of the van, its size, its height and its look" do
    {build, van} = van("transit_148_passenger")
    living = Build.zone(build, van, :living)
    roof = Build.zone(build, van, :van_roof)
    {:ok, build, seat} = Build.add_item(build, living.id, "van_seat")
    {:ok, build, fan} = Build.add_item(build, roof.id, "van_fan")
    bay = Build.zone(build, van, :bay)
    {:ok, build, station} = Build.add_item(build, bay.id, "power_station")
    {:ok, build} = Build.update_item(build, station, %{"model" => "pecron_e3600lfp"})
    scene = scene(build, van)
    items = Map.new(scene.items, &{&1.id, &1})

    assert %{zone: zone, w: 54, d: 22, h: 40, roof: false, look: "van_seat:3", z: 0} =
             items[seat]

    assert zone == living.id
    {:ok, item} = Build.item(build, seat)
    assert items[seat].y == living.plan.y + item.at.y
    assert %{roof: true, look: "van_fan"} = items[fan]
    assert String.starts_with?(items[station].look, "power_station")

    # The model of a look is JSON: lists and texts.
    assert [["prism" | _] | _] = Enum.drop(scene.looks["van_seat:3"], 1)
    assert hd(scene.looks["van_seat:3"]) |> hd() == "box"
    assert {:ok, _text} = Jason.encode(scene)
  end

  test "a model as JSON: lists, texts, and the maps of a hull" do
    assert VanScene.encode([{:box, {0, 0, 0}, :white}, %{belt: {1, :x}, round: true, none: nil}]) ==
             [["box", [0, 0, 0], "white"], %{belt: [1, "x"], round: true, none: nil}]
  end
end
