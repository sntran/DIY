defmodule DIYWeb.VanScene do
  @moduledoc """
  The van as one scene for the browser (the hook VanScene,
  `assets/js/scene.js`). The browser draws the scene in two views: from
  above (to place the items) and in 3D (to look). The server only gives
  the facts of the scene. It does not draw it.

  The scene has:

  - `van`: the model of the van and its sizes (inches). A Ford Transit 148
    in with a high roof has the model of World (sntran/World), a file of
    `priv/static/scene/models`. Another van has a simple shell.
  - `zones`: the zones of the van with a plan, in inches on the level of
    the van. The cargo floor is from x = 0 (the side of the sliding door)
    to x = the cargo width (the side of the driver), and from y = 0 (the
    doors at the back) to the front.
  - `items`: the items in the zones. Each item has its back corner (x, y),
    its size (w, d, h), its turn, the height of its bottom over the floor
    (z), and its look. An item of the roof is on the roof.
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

  @doc "The scene of a van in a build, as a map for JSON."
  def scene(build, van) do
    model = van.params["model"]
    size = Catalog.van_size(model)
    zones = for zone <- Build.zones(build, van.id), zone.plan != nil, do: zone

    items =
      for zone <- zones,
          item <- Cutaway.stacked(Build.items_in(build, zone.id)),
          item.at != nil,
          do: item(item, zone)

    %{
      van: %{
        id: van.id,
        model: model,
        world: @world[model],
        width: size.cargo_width,
        length: size.cargo_length,
        height: size.cargo_height,
        cab: Layout.cab()
      },
      zones:
        for(
          zone <- zones,
          do: %{id: zone.id, name: zone.name, place: zone.place, plan: zone.plan}
        ),
      items: Enum.map(items, &Map.delete(&1, :model)),
      looks: Map.new(items, &{&1.look, encode(&1.model)})
    }
  end

  defp item(item, zone) do
    {w, d, h} = Layout.size(item)
    look = Shapes.look(item)

    %{
      id: item.id,
      zone: zone.id,
      name: Catalog.name(item),
      x: zone.plan.x + item.at.x,
      y: zone.plan.y + item.at.y,
      w: w,
      d: d,
      h: h,
      turn: item.turn,
      z: Catalog.lift(item.type) + Map.get(item, :base_top, 0),
      roof: zone.place == :van_roof,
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
