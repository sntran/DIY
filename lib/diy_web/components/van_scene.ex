defmodule DIYWeb.VanScene do
  @moduledoc """
  The van as one scene for the browser (the hook Scene,
  `assets/js/scene.js`). The browser draws the scene in two views: from
  above (to place the items) and in 3D (to look). The server only gives
  the facts of the scene. It does not draw it. The facts are as for the
  house (`DIYWeb.HouseScene`):

  - `model`: the model of World (sntran/World) of a Ford Transit 148 in
    with a high roof, a file of `priv/static/scene/models`. Another van
    has a simple shell (a room with no id).
  - `frame`: the van in the scene. On the plan, the cargo floor is from
    x = 0 (the side of the sliding door) to x = the cargo width (the side
    of the driver), and from y = 0 (the doors at the back) to the front.
    `top`: a tall canvas shows the front of the van at its top. `turn`: a
    wide canvas shows the front of the van at its right.
  - `levels`: the inside and the roof.
  - `rooms`: the zones of the van with a plan (inches). A zone of the cab
    or of the engine does not move.
  - `items`: the items in the zones. Each item has its back corner (x, y),
    its size (w, d, h), its turn, the height of its bottom (`base`,
    meters), and its look.
  - `looks`: the model of each look (`DIYWeb.Icon.Shapes.model/1`), as the
    parts of the model (a box, a cylinder, a prism, a face, a hull or a
    group of parts), in meters.
  """

  alias DIY.{Build, Catalog, Layout}
  alias DIYWeb.Cutaway
  alias DIYWeb.Icon.Shapes

  # The vans that have the model of World: a Ford Transit, 148 in, with a
  # high roof.
  @world %{
    "transit_148" => "/scene/models/ford_transit_148_camper.gltf.json",
    "transit_148_passenger" => "/scene/models/ford_transit_148_camper.gltf.json"
  }

  # The model of World has meters: X to the side of the driver from the
  # middle, Y up from the ground, and Z to the front. Its floor is 0.73 m
  # over the ground, and the doors at the back are at Z = -2.91 m on the
  # floor. The roof is at 2.76 m. "Inside" is cut 2.2 m over the ground,
  # over the heads of the seats of the cab: the view from above shows the
  # cab too.
  @m 0.0254
  @floor 0.73
  @back 2.91
  @roof 2.76
  @cut 2.2

  @doc "The scene of a van in a build, as a map for JSON."
  def scene(build, van) do
    model = van.params["model"]
    size = Catalog.van_size(model)
    zones = for zone <- Build.zones(build, van.id), zone.plan != nil, do: zone
    width = size.cargo_width * @m
    length = (size.cargo_length + Layout.cab()) * @m

    items =
      for zone <- zones,
          item <- Cutaway.stacked(Build.items_in(build, zone.id)),
          item.at != nil,
          do: item(item, zone)

    %{
      kind: "van",
      frame: %{cx: width / 2, cy: @back},
      top: "front",
      box: %{x0: -0.5, y0: -0.6, x1: width + 0.5, y1: length + 1.6},
      turn: true,
      levels: [
        %{id: "inside", name: "Inside", floor: @floor, cut: @cut},
        %{id: "roof", name: "Roof", floor: @roof, cut: nil}
      ],
      level: "inside",
      rooms: Enum.map(zones, &zone/1) ++ shell(@world[model], size),
      items: Enum.map(items, &Map.delete(&1, :model)),
      looks: Map.new(items, &{&1.look, encode(&1.model)}),
      ground: nil,
      model: @world[model],
      eye: %{target: [0, 1, -0.4], position: [-3.2, 6.2, -3.8], near: 2, far: 14}
    }
  end

  defp zone(zone) do
    roof? = zone.place == :van_roof

    %{
      id: zone.id,
      name: zone.name,
      level: if(roof?, do: "roof", else: "inside"),
      place: Atom.to_string(zone.place),
      plan: zone.plan,
      z: if(roof?, do: @roof, else: @floor),
      slab: 0,
      floor: nil,
      walls: [],
      height: 0,
      roof: nil,
      movable: not Layout.fixed?(zone)
    }
  end

  # A van with no model of World: the floor of its cargo, and low walls on
  # three sides. It has no id: a tap on it chooses no zone.
  defp shell(nil, size) do
    {w, l} = {size.cargo_width, size.cargo_length}

    [
      %{
        id: nil,
        name: nil,
        level: "inside",
        place: "shell",
        plan: %{x: 0, y: 0, w: w, d: l},
        z: @floor,
        slab: 0.04,
        floor: "ply",
        walls: [
          %{at: [0, 0, 0, l], open: []},
          %{at: [w, 0, w, l], open: []},
          %{at: [0, 0, w, 0], open: []}
        ],
        height: 0.3,
        roof: nil,
        movable: false
      }
    ]
  end

  defp shell(_world, _size), do: []

  defp item(item, zone) do
    {w, d, h} = Layout.size(item)
    look = Shapes.look(item)
    floor = if zone.place == :van_roof, do: @roof, else: @floor

    %{
      id: item.id,
      room: zone.id,
      level: if(zone.place == :van_roof, do: "roof", else: "inside"),
      name: Catalog.name(item),
      planned: item.planned,
      x: zone.plan.x + item.at.x,
      y: zone.plan.y + item.at.y,
      w: w,
      d: d,
      h: h,
      turn: item.turn,
      base: floor + (Catalog.lift(item.type) + Map.get(item, :base_top, 0)) * @m,
      look: key(look),
      model: Shapes.model(look)
    }
  end

  # The key of a look: its parts with a colon.
  defp key(look) when is_tuple(look), do: look |> Tuple.to_list() |> Enum.join(":")
  defp key(look), do: look

  @doc """
  A model for JSON: a tuple is a list, and an atom (but `true`, `false` and
  `nil`) is a text. A map (the shape of a hull) keeps its keys.
  """
  def encode(value) when is_tuple(value), do: value |> Tuple.to_list() |> encode()
  def encode(value) when is_list(value), do: Enum.map(value, &encode/1)
  def encode(value) when is_map(value), do: Map.new(value, fn {k, v} -> {k, encode(v)} end)
  def encode(value) when is_boolean(value) or is_nil(value), do: value
  def encode(value) when is_atom(value), do: Atom.to_string(value)
  def encode(value), do: value
end
