defmodule DIYWeb.HouseScene do
  @moduledoc """
  The house as one scene for the browser (the hook Scene,
  `assets/js/scene.js`). The browser draws the scene in two views: from
  above (to place the items and to move the rooms) and in 3D (to look).
  The server only gives the facts of the scene. It does not draw it.

  The facts are as for a van (`DIYWeb.VanScene`):

  - `frame`: the middle of the scene on the plan (meters).
  - `top`: the view from above has the back of the house (y = 0) at the
    top, as the other plans of the house. The move buttons have the same
    axes (`DIYWeb.Inside.moves/1`).
  - `box`: the part of the plan that the view from above shows (meters):
    the lot.
  - `levels`: the levels from the bottom to the top. Floor 1 has the rooms
    around the house too. A level has the height of its floor and the
    height of its cut (meters). The walls of a level are cut 1.2 m over
    its floor, so the view from above shows the rooms as a plan. The roof
    has no cut.
  - `rooms`: the rooms with a plan (inches), the height of the floor (`z`,
    meters), the thickness of its slab, the material of the floor, the
    walls and their height, and the roof (a grid of heights) of a roof. A
    wall has its line on the plan (`at`, inches) and its openings (`open`):
    the doors, and the windows of a wall on the outside.
  - `items`: the items, the furniture of the rooms (with no id: they do
    not move), and the ghosts of the devices of Home Assistant (with the
    id of the device in `ghost`). An item has its back corner on the plan
    (x, y, inches), its size, its turn, the height of its bottom (`base`,
    meters) and its look. A planned item is pale. The hub of Home
    Assistant (`hub`) has a pill with the light of the link.
  - `looks`: the model of each look, in meters.
  - `ground`: the lot (meters on the plan).
  - `eye`: the start of the 3D view.

  The heights are real: a floor is 2.7 m over the floor under it (walls of
  2.4 m on a slab of 0.3 m).
  """

  alias DIY.{Build, Catalog, Layout, Roof}
  alias DIYWeb.{Cutaway, Decor, VanScene}
  alias DIYWeb.Icon.Shapes

  @m 0.0254
  @slab 0.3
  @story 2.7
  @wall 2.4
  @attic 0.5
  @cut 1.2

  @doc """
  The scene of the house of a build (`DIY.Build.house_view/1`), with the
  ghosts of the devices of Home Assistant, as a map for JSON.
  """
  def scene(build, ghosts) do
    floors = build.house.floors
    rooms = Enum.filter(build.rooms, & &1.plan)
    by_layer = Enum.group_by(rooms, &Layout.layer/1)
    items = build.items |> Cutaway.stacked() |> Enum.group_by(& &1.room)

    layers =
      [{"ground", "Floor 1"}] ++
        for(f <- 2..floors//1, do: {"f#{f}", "Floor #{f}"}) ++
        [{"attic", "Attic"}, {"roof", "Roof"}]

    levels =
      for {id, name} <- layers, id in ~w(ground f2 f3) or Map.has_key?(by_layer, id) do
        floor = floor(id, floors)
        %{id: id, name: name, floor: floor, cut: if(id != "roof", do: floor + @cut)}
      end

    room_facts =
      for {layer, in_layer} <- by_layer, room <- in_layer do
        room(room, layer, in_layer, build, floors)
      end

    z = Map.new(room_facts, &{&1.id, &1.z})

    things =
      for {layer, in_layer} <- by_layer,
          thing <- things(layer, in_layer, items, z, ghosts),
          do: thing

    lot = lot(rooms, build)
    span = max(lot.x1 - lot.x0, lot.y1 - lot.y0)

    %{
      kind: "house",
      frame: %{cx: (lot.x0 + lot.x1) / 2, cy: (lot.y0 + lot.y1) / 2},
      top: "back",
      box: lot,
      turn: false,
      levels: levels,
      level: "ground",
      rooms: Enum.sort_by(room_facts, &{&1.z, &1.id}),
      items: Enum.map(things, &Map.delete(&1, :model)),
      looks: Map.new(things, &{&1.look, VanScene.encode(&1.model)}),
      ground: lot,
      model: nil,
      eye: %{
        target: [0, 1.2, 0],
        position: [0.45 * span, 1.2 + 0.6 * span, 0.45 * span],
        fit: 0.46 * :math.sqrt(:math.pow(lot.x1 - lot.x0, 2) + :math.pow(lot.y1 - lot.y0, 2)),
        near: 3,
        far: 6 * span + 20
      }
    }
  end

  @doc "The height of the floor of a layer of a house of `floors` floors (meters)."
  def floor("ground", _floors), do: @slab
  def floor("f" <> n, _floors), do: (String.to_integer(n) - 1) * @story + @slab
  def floor(_attic_or_roof, floors), do: floors * @story + @slab

  defp room(room, layer, in_layer, build, floors) do
    base = floor(layer, floors)
    outdoor? = room.place == :outdoor
    roof? = room.place == :roof and layer == "roof"
    p = room.plan

    %{
      id: room.id,
      name: room.name,
      level: layer,
      place: Atom.to_string(room.place),
      plan: p,
      z: if(outdoor?, do: 0.02, else: base),
      slab: if(outdoor?, do: 0.02, else: if(roof?, do: 0, else: @slab)),
      floor: if(roof?, do: nil, else: Cutaway.material(room)),
      walls: if(room.place == :indoor, do: walls(room, layer, in_layer, build), else: []),
      height: if(layer == "attic", do: @attic, else: @wall),
      roof: if(roof?, do: roof(room, base)),
      movable: true
    }
  end

  # The walls of a room inside: a line on each side of its plan (inches).
  # A part of a side on a room that it is open to has no wall
  # (`DIY.Build.open_to/2`). A wall has its openings (`openings/4`): the
  # doors, and the windows of a wall on the outside. A wall between two
  # rooms is on the line between them.
  defp walls(room, layer, in_layer, build) do
    open = Build.open_to(build, room.id)
    gaps = Build.doorway_gaps(build, room.id)
    p = room.plan
    inside = Enum.filter(in_layer, &(&1.place == :indoor and &1.id != room.id))

    for side <- ~w(x0 x1 y0 y1),
        {line, range} = edge(p, side),
        next = for(other <- inside, across(other.plan, side) == line, do: other),
        {opened, closed} = Enum.split_with(next, &(&1.id in open)),
        {a, b} <- subtract([range], Enum.map(opened, &along(&1.plan, side))) do
      doors = for {^side, {g0, g1}} <- gaps, g1 > a and g0 < b, do: {max(g0, a), min(g1, b)}

      outside =
        if layer == "attic",
          do: [],
          else: subtract([{a, b}], Enum.map(closed, &along(&1.plan, side)))

      %{at: segment(side, line, a, b), open: openings(a, doors, outside)}
    end
  end

  @door 2.05
  @sill 0.9
  @head 2.1

  @doc """
  The openings of a wall that starts at `a` (inches along its side): each
  door (2.05 m high), and the windows of its parts on the outside. A part
  of 42 in or more has a window from 0.9 m to 2.1 m over the floor, 4 feet
  wide at most. A long part has one window for each 10 feet. A window does
  not go over a door. An opening is `[from, to, low, high, glass]`: from
  and to are inches from the start of the wall.
  """
  def openings(a, doors, outside) do
    doors = for {g0, g1} <- doors, do: [g0 - a, g1 - a, 0, @door, false]

    windows =
      for {c, d} <- outside,
          d - c >= 42,
          n = max(1, div(round(d - c), 120)),
          k <- 0..(n - 1),
          middle = c + (d - c) * (k + 0.5) / n,
          half = min(48, (d - c) / n - 18) / 2,
          half >= 9,
          not Enum.any?(doors, fn [f, t | _] ->
            f + a < middle + half and t + a > middle - half
          end),
          do: [middle - half - a, middle + half - a, @sill, @head, true]

    doors ++ windows
  end

  defp edge(p, "x0"), do: {p.x, {p.y, p.y + p.d}}
  defp edge(p, "x1"), do: {p.x + p.w, {p.y, p.y + p.d}}
  defp edge(p, "y0"), do: {p.y, {p.x, p.x + p.w}}
  defp edge(p, "y1"), do: {p.y + p.d, {p.x, p.x + p.w}}

  # The line of the side of a room that touches a room on `side`.
  defp across(p, "x0"), do: p.x + p.w
  defp across(p, "x1"), do: p.x
  defp across(p, "y0"), do: p.y + p.d
  defp across(p, "y1"), do: p.y

  defp along(p, side) when side in ~w(x0 x1), do: {p.y, p.y + p.d}
  defp along(p, _side), do: {p.x, p.x + p.w}

  defp segment(side, line, a, b) when side in ~w(x0 x1), do: [line, a, line, b]
  defp segment(_side, line, a, b), do: [a, line, b, line]

  @doc "The parts of ranges that stay after the cuts. A part has a length."
  def subtract(ranges, cuts) do
    cuts
    |> Enum.reduce(ranges, fn {c, d}, ranges ->
      Enum.flat_map(ranges, fn {a, b} -> [{a, min(b, c)}, {max(a, d), b}] end)
    end)
    |> Enum.filter(fn {a, b} -> b > a end)
  end

  # The roof of a room: the heights of its slopes (meters) on a grid of 3
  # by 3 points of its plan (`DIY.Roof.height/2`). The grid has the ridge
  # at its middle line, so the slopes are exact.
  defp roof(room, eaves) do
    p = room.plan

    %{
      n: 3,
      heights:
        for j <- 0..2 do
          for i <- 0..2,
              do: eaves + Roof.height(room, {p.x + p.w * i / 2, p.y + p.d * j / 2}) * @m
        end
    }
  end

  # The items, the furniture and the ghosts of the rooms of a layer.
  defp things(layer, rooms, items, z, ghosts) do
    house = Decor.house(rooms)

    for room <- rooms, thing <- room_things(room, layer, {rooms, items, house}, z, ghosts) do
      thing
    end
  end

  defp room_things(room, layer, {rooms, items, house}, z, ghosts) do
    mine = Map.get(items, room.id, [])
    floor = z[room.id]

    around =
      for other <- rooms,
          other.id != room.id,
          box <-
            Decor.boxes(
              Map.get(items, other.id, []),
              {other.plan.x - room.plan.x, other.plan.y - room.plan.y},
              z[other.id] - floor
            ),
          do: box

    decor =
      for {model, x, y, turn} <- Decor.pieces(room, mine, around, house) do
        {{x0, y0, z0}, {x1, y1, z1}} = Shapes.bounds(model)

        %{
          id: nil,
          room: room.id,
          level: layer,
          x: room.plan.x + x,
          y: room.plan.y + y,
          w: (x1 - x0) / @m,
          d: (y1 - y0) / @m,
          h: (z1 - z0) / @m,
          turn: turn,
          base: floor,
          look: "decor:#{:erlang.phash2(model)}",
          model: model
        }
      end

    placed = for item <- mine, item.at != nil, do: item(item, room, layer, floor)

    ghosted =
      for ghost <- ghosts, ghost.room == room.id do
        look = Shapes.look(%{type: ghost.type, params: Catalog.defaults(ghost.type)})
        {w, d, h} = Catalog.size(ghost.type)

        %{
          id: nil,
          ghost: ghost.device,
          name: ghost.name,
          room: room.id,
          level: layer,
          x: room.plan.x + ghost.at.x,
          y: room.plan.y + ghost.at.y,
          w: w,
          d: d,
          h: h,
          turn: 0,
          base: floor + Catalog.lift(ghost.type) * @m,
          look: key(look),
          model: Shapes.model(look)
        }
      end

    decor ++ placed ++ ghosted
  end

  defp item(item, room, layer, floor) do
    {w, d, h} = Layout.size(item)
    {ew, ed} = Layout.extent(item)
    {x, y} = {room.plan.x + item.at.x, room.plan.y + item.at.y}
    look = Shapes.look(item)

    # On a roof, an item stands on the slope at its middle.
    base =
      if room.place == :roof and room.level == "roof",
        do: floor + Roof.height(room, {x + ew / 2, y + ed / 2}) * @m,
        else: floor + (Catalog.lift(item.type) + Map.get(item, :base_top, 0)) * @m

    %{
      id: item.id,
      room: room.id,
      level: layer,
      name: Catalog.name(item),
      planned: item.planned,
      hub: item.type == "home_assistant",
      x: x,
      y: y,
      w: w,
      d: d,
      h: h,
      turn: item.turn,
      base: base,
      look: key(look),
      model: Shapes.model(look)
    }
  end

  defp key(look) when is_tuple(look), do: look |> Tuple.to_list() |> Enum.join(":")
  defp key(look), do: look

  # The lot: the rooms and the house, and 1.6 m round them (meters).
  defp lot(rooms, build) do
    plans = [Layout.house_box(build) | Enum.map(rooms, & &1.plan)]
    x0 = plans |> Enum.map(& &1.x) |> Enum.min()
    y0 = plans |> Enum.map(& &1.y) |> Enum.min()
    x1 = plans |> Enum.map(&(&1.x + &1.w)) |> Enum.max()
    y1 = plans |> Enum.map(&(&1.y + &1.d)) |> Enum.max()
    %{x0: x0 * @m - 1.6, y0: y0 * @m - 1.6, x1: x1 * @m + 1.6, y1: y1 * @m + 1.6}
  end
end
