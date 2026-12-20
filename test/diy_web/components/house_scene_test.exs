defmodule DIYWeb.HouseSceneTest do
  use ExUnit.Case, async: true

  alias DIY.{Build, House}
  alias DIYWeb.HouseScene

  defp house(floors) do
    {house, rooms, items} =
      House.preset(%{size: 1800, year: 2005, floors: floors, heat: "gas", lot: nil})

    {:ok, build} = Build.choose_door(Build.new(), "my_house")
    Build.put_house(build, house, rooms, items)
  end

  defp room(build, name), do: Enum.find(build.rooms, &(&1.name == name))
  defp fact(scene, id), do: Enum.find(scene.rooms, &(&1.id == id))

  test "the levels of a house: the floors, the attic and the roof, with real heights" do
    build = house(2)
    scene = HouseScene.scene(build, [])

    assert %{kind: "house", top: "back", turn: false, level: "ground", model: nil} = scene
    ids = Enum.map(scene.levels, & &1.id)
    assert ["ground", "f2" | _] = ids
    assert List.last(ids) == "roof"
    # A floor is 2.7 m over the floor under it. The walls are cut 1.2 m
    # over the floor. The roof has no cut.
    assert %{floor: 0.3, cut: 1.5} = Enum.find(scene.levels, &(&1.id == "ground"))
    assert_in_delta Enum.find(scene.levels, &(&1.id == "f2")).floor, 3.0, 1.0e-9
    assert %{cut: nil} = Enum.find(scene.levels, &(&1.id == "roof"))
    assert HouseScene.floor("roof", 2) == HouseScene.floor("attic", 2)

    # The lot is round the house. The 3D view starts over it, at the front
    # and the right.
    assert scene.ground == scene.box
    assert scene.box.x0 < scene.box.x1 and scene.box.y0 < scene.box.y1
    assert [x, y, z] = scene.eye.position
    assert x > 0 and y > 0 and z > 0 and scene.eye.fit > 0
    assert {:ok, _text} = Jason.encode(scene)
  end

  test "a room: its floor, its slab, its walls, and a yard with no walls" do
    build = house(1)
    scene = HouseScene.scene(build, [])
    kitchen = room(build, "Kitchen")
    yard = room(build, "Backyard")

    assert %{level: "ground", z: 0.3, slab: 0.3, height: 2.4, roof: nil, movable: true} =
             fact(scene, kitchen.id)

    p = kitchen.plan
    walls = Map.new(fact(scene, kitchen.id).walls, &{&1.at, &1.open})

    # With no door and no open room, the walls are the four sides. The
    # sides on the outside (the left, and the backyard at the front) have a
    # window in the middle. The sides on the bedrooms and on the living room
    # have none.
    assert Map.keys(walls) |> Enum.sort() ==
             Enum.sort([
               [p.x, p.y, p.x, p.y + p.d],
               [p.x + p.w, p.y, p.x + p.w, p.y + p.d],
               [p.x, p.y, p.x + p.w, p.y],
               [p.x, p.y + p.d, p.x + p.w, p.y + p.d]
             ])

    assert walls[[p.x, p.y, p.x, p.y + p.d]] == [[72.0, 120.0, 0.9, 2.1, true]]
    assert walls[[p.x, p.y + p.d, p.x + p.w, p.y + p.d]] == [[78.0, 126.0, 0.9, 2.1, true]]
    assert walls[[p.x, p.y, p.x + p.w, p.y]] == []
    assert walls[[p.x + p.w, p.y, p.x + p.w, p.y + p.d]] == []

    assert %{walls: [], z: 0.02, slab: 0.02, place: "outdoor"} = fact(scene, yard.id)
    # The furniture of the rooms is in the scene, with no id.
    assert Enum.any?(scene.items, &(&1.id == nil and String.starts_with?(&1.look, "decor:")))
  end

  test "an open room has no wall to it, and a door is a gap in the wall" do
    build = house(1)

    [kitchen, living, bedroom] =
      for n <- ["Kitchen", "Living room", "Bedroom 1"], do: room(build, n)

    {:ok, open} = Build.set_open(build, kitchen.id, [living.id, bedroom.id])
    walls = fact(HouseScene.scene(open, []), kitchen.id).walls
    p = kitchen.plan

    # No wall on the side of the living room, nor on the side of bedroom 1.
    lines = Enum.map(walls, & &1.at)
    refute [p.x + p.w, p.y, p.x + p.w, p.y + p.d] in lines
    # At the back, a wall stays only on the side of bedroom 2.
    back = for [x0, y0, x1, y1] <- lines, y0 == p.y and y1 == p.y, do: {x0, x1}
    assert back == [{bedroom.plan.x + bedroom.plan.w, p.x + p.w}]

    # A door is an opening of 2.05 m in the wall on the living room.
    {:ok, door} = Build.set_doorways(build, kitchen.id, %{living.id => nil})
    [{"x1", {a, b}}] = Build.doorway_gaps(door, kitchen.id)
    line = p.x + p.w
    walls = Map.new(fact(HouseScene.scene(door, []), kitchen.id).walls, &{&1.at, &1.open})
    assert walls[[line, p.y, line, p.y + p.d]] == [[a - p.y, b - p.y, 0, 2.05, false]]
  end

  test "the openings of a wall: doors, and windows on the outside" do
    # A long part: one window for each 10 feet.
    assert [[_, _, 0.9, 2.1, true], [_, _, 0.9, 2.1, true]] =
             HouseScene.openings(0, [], [{0, 240}])

    # A part shorter than 42 in has no window.
    assert HouseScene.openings(0, [], [{0, 40}]) == []
    # A window does not go over a door. The places are from the start.
    assert HouseScene.openings(100, [{150, 182}], [{100, 220}]) == [[50, 82, 0, 2.05, false]]

    assert [[0, 32, 0, 2.05, false], [76.0, 124.0, 0.9, 2.1, true]] =
             HouseScene.openings(100, [{100, 132}], [{150, 250}])
  end

  test "the attic has no windows" do
    build = house(1)
    attic = Enum.find(HouseScene.scene(build, []).rooms, &(&1.level == "attic"))
    assert attic == nil or Enum.all?(attic.walls, &(&1.open == []))
  end

  test "the parts of a range after the cuts" do
    assert HouseScene.subtract([{0, 10}], [{2, 4}, {8, 12}]) == [{0, 2}, {4, 8}]
    assert HouseScene.subtract([{0, 10}], [{-1, 11}]) == []
  end

  test "the roof: its heights on a grid, and an item on its slope" do
    build = house(1)
    roof = Enum.find(build.rooms, &(&1.place == :roof))
    {:ok, build, vent} = Build.add_item(build, roof.id, "solar_panels")
    scene = HouseScene.scene(build, [])
    eaves = HouseScene.floor("roof", 1)

    assert %{level: "roof", floor: nil, slab: 0, roof: %{n: 3, heights: heights}} =
             fact(scene, roof.id)

    flat = List.flatten(heights)
    assert length(flat) == 9
    assert Enum.min(flat) >= eaves - 1.0e-9 and Enum.max(flat) > eaves
    item = Enum.find(scene.items, &(&1.id == vent))
    assert %{level: "roof", planned: false, hub: false} = item
    assert item.base >= eaves
  end

  test "a ghost of a device of Home Assistant: its model, with no id" do
    build = house(1)
    kitchen = room(build, "Kitchen")
    ghost = %{device: "d1", name: "TV", type: "tv", room: kitchen.id, at: %{x: 12, y: 12}}
    scene = HouseScene.scene(build, [ghost])

    assert %{id: nil, ghost: "d1", name: "TV", level: "ground", turn: 0, look: "tv"} =
             Enum.find(scene.items, &(&1[:ghost] == "d1"))

    assert scene.looks["tv"]
    assert Enum.find(scene.items, &(&1[:ghost] == "d1")).x == kitchen.plan.x + 12
  end
end
