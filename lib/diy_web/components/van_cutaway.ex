defmodule DIYWeb.VanCutaway do
  @moduledoc """
  The inside of a camper van at scale, cut open as the house is
  (`DIYWeb.Cutaway`). The van has two layers: its floor, and its roof over
  it with a gap. The same component draws it (`DIYWeb.Cutaway.cutaway/1`),
  and the same hook moves the items and the zones.

  The plan of the van is `DIY.Layout.van_box/1`. `x` goes across the van,
  from its right side (the side of the sliding door). `y` goes along it,
  from the doors at the back to the cab. The zones (`DIY.Catalog.zones/0`)
  are the rooms of the van. The cab, the engine bay and the roof of the van
  are fixed: they have no handles.

  The camera of a van (`DIYWeb.Camera.van/0`) is at its left side (the
  side of the driver). The cab is at the left of the screen. The floor
  shows the parts of the model of the van (`DIY.Catalog.van_size/1`). The
  wall on the right side has the full height of the cargo area, with the
  opening of the sliding door. The doors at the back are cut on a slope:
  full at the right side, and near the floor at the left side. The wall on
  the left side is cut near the floor. The floor also shows the wheel
  wells, the wheels, the seats, the dash and the steering wheel. The engine
  bay is open in front of the dash, with the engine, the fenders and the
  front of the van. The lid of the hood is on the layer of the roof.
  The shell of the build gives the materials: the floor of wood, the walls
  with panels, and the insulation in the cut of the walls.
  """

  alias DIY.{Build, Catalog, Layout}
  alias DIYWeb.{Camera, Cutaway, Geometry}
  alias DIYWeb.Icon.Shapes

  # One inch in meters.
  @m 0.0254

  # The numbers of the picture, in inches. They are near the real vans, but
  # they are for the picture only. They are the cargo floor over the
  # ground, the radius of a tire, and the length and the height of a wheel
  # well. Then the opening of the sliding door.
  @floor 24
  @tire 15
  @well_d 34
  @well_h 11
  @door 48

  # The cut of a wall near the floor (meters).
  @low 0.25

  # The windows of a passenger van, in inches. On the side of the sliding
  # door, behind the door: the middle window and the rear quarter window
  # (from the back, along y). The glass sizes are of the aftermarket
  # windows that fit the factory openings (VWD TR202, 999 by 730 mm; VWD
  # TR204, 668 by 712 mm), less 1 in at each edge under the body. In the
  # doors at the back: the glass is 31.4 by 32.8 in (AM Auto FT14). The
  # places along the van and the heights over the floor are from photos,
  # so they are a guess. The window of the passenger door in the cab has
  # its front edge on a slant, along the pillar of the windshield.
  @windows %{
    "transit_148_passenger" => %{side: [{44, 82}, {15, 40}], z: {33, 60}, rear: {31.4, 31, 63.8}}
  }

  @doc """
  The two layers of a van (its floor and its roof), and the box of the
  SVG, as `DIYWeb.Cutaway.view/1` gives them.
  """
  def view(build, van) do
    camera = Camera.van()
    size = Catalog.van_size(van.params["model"])
    zones = Build.zones(build, van.id)

    shell =
      for zone <- zones,
          zone.place == :shell,
          item <- Build.items_in(build, zone.id),
          do: item.type

    {on_roof, on_floor} =
      zones |> Enum.filter(& &1.plan) |> Enum.split_with(&(&1.place == :van_roof))

    items = Enum.group_by(build.items, & &1.room)
    # The roof is high over the floor, so that the two do not overlap on
    # the screen (as the floors of the house).
    box = %{w: size.cargo_width * @m, d: (size.cargo_length + Layout.cab()) * @m}
    roof_z = Cutaway.gap(camera, box, size.cargo_height * @m)

    Cutaway.frame(
      [
        floor_layer(van, size, on_floor, items, shell, camera),
        roof_layer(van, size, on_roof, items, roof_z, camera)
      ],
      camera
    )
  end

  ## The floor

  defp floor_layer(van, size, zones, items, shell, camera) do
    t = side(size)
    {cw, cab_end} = {size.cargo_width, size.cargo_length + Layout.cab()}
    axles = DIY.Van.axles(van)
    floor = if "van_floor" in shell, do: "wood", else: "vmetal"

    swivels =
      for zone <- zones,
          zone.place == :cab,
          item <- Map.get(items, zone.id, []),
          item.type == "swivel_seat",
          do: {zone, item}

    item_views =
      for zone <- zones,
          item <- Map.get(items, zone.id, []),
          do: Cutaway.item_view(item, zone, 0.0, camera)

    Cutaway.layer(%{id: "floor", name: "Floor of the van", z: 0.0, camera: camera}, %{
      ground: ground(size, t, axles.nose, camera) ++ wheels(size, t, axles, camera),
      low: [],
      slabs:
        solid(
          camera,
          {-t * @m, -t * @m, -0.16},
          {(cw + 2 * t) * @m, (cab_end + t) * @m, 0.16},
          "white"
        ) ++ engine_body(t, axles.nose, van, camera),
      rooms:
        for zone <- zones do
          surface =
            Cutaway.floor(zone, 0.0, zone_floor(zone.place, floor), camera, Layout.fixed?(zone))

          if zone.place == :engine,
            do: %{surface | polys: surface.polys ++ engine_marks(zone.plan)},
            else: surface
        end,
      objects:
        walls(size, t, shell, camera) ++
          wells(size, axles.rear, camera) ++
          seats(size, swivels, camera) ++
          windows(size, van.params["model"], camera) ++
          cab(size, camera) ++ engine_bay(t, axles.nose, van, camera) ++ item_views,
      labels: Enum.map(zones, &Cutaway.label(&1, 0.0, camera))
    })
  end

  # The material of the floor of a zone. The cab has a mat, and the engine
  # bay is metal. The other zones have the floor of the shell.
  defp zone_floor(:cab, _floor), do: "vmat"
  defp zone_floor(:engine, _floor), do: "vmetal"
  defp zone_floor(_place, floor), do: floor

  # The thickness of a side of the van, in inches: the body is wider than
  # the cargo floor.
  defp side(size), do: max(2, div(size.width - size.cargo_width, 2))

  # A tile of the ground under the van, with a pad of asphalt.
  defp ground(size, t, front, camera) do
    {x0, y0, w, d} = {-t - 30, -t - 40, size.cargo_width + 2 * t + 60, front + t + 70}
    z = -@floor * @m
    lot = Geometry.box({x0 * @m, y0 * @m, z - 0.45}, {w * @m, d * @m, 0.45})

    Camera.faces(camera, lot, "p-lot") ++
      [
        {[
           {(x0 + 12) * @m, (y0 + 12) * @m, z},
           {(x0 + w - 12) * @m, (y0 + 12) * @m, z},
           {(x0 + w - 12) * @m, (y0 + d - 12) * @m, z},
           {(x0 + 12) * @m, (y0 + d - 12) * @m, z}
         ], "p-floor p-asphalt"}
      ]
  end

  # The four wheels at the axles of the model, under the body. Each is a
  # tire with its hub on its outer face (x + w), to the camera.
  defp wheels(size, t, axles, camera) do
    {r, z} = {@tire * @m, (-@floor + @tire) * @m}

    for y <- [axles.rear, axles.front],
        x <- [-t + 1, size.cargo_width + t - 10],
        part <- tire({x * @m, y * @m, z}, r, camera),
        do: part
  end

  defp tire({x, y, z}, r, camera) do
    w = 9 * @m
    outer = {x + w, y, z}
    hub = Geometry.add(outer, {0.005, 0, 0})

    solid(camera, {x, y - r * 0.9, z - r}, {w, 1.8 * r, 2 * r}, "dark") ++
      [
        {Geometry.circle(outer, {0, 1, 0}, {0, 0, 1}, r), "i-black"},
        {Geometry.circle(hub, {0, 1, 0}, {0, 0, 1}, r * 0.5), "i-steel-r"}
      ]
  end

  # The walls of the van. The right side (x = 0, far from the camera) has
  # the full height of the cargo area, and the opening of the sliding door.
  # The doors at the back are cut on a slope (`DIYWeb.Cutaway.slope/3`):
  # full at the right side, and near the floor at the left side. The left
  # side (the side of the driver, near the camera) is cut near the floor.
  # Panels and insulation of the shell show on the walls and in their cut.
  # The wall at the back fills the two corners.
  defp walls(size, t, shell, camera) do
    {cw, cargo, cab_end} = {size.cargo_width, size.cargo_length, size.cargo_length + Layout.cab()}
    material = if "walls" in shell, do: "p-vpanel", else: "p-vwall"
    top = if "insulation" in shell, do: "p-vinsul-t", else: material <> "-t"
    full = size.cargo_height * @m
    {door0, door1} = {cargo - @door - 2, cargo - 2}
    slope = &Cutaway.slope(&1, {0, cw}, {full, @low})
    classes = {material, top, camera}

    [
      wall(
        "back",
        {-t, -t},
        {cw + 2 * t, t},
        {0, 0, cw, 0},
        {slope.(-t), slope.(cw + t)},
        classes
      ),
      wall("right-back", {-t, 0}, {t, door0}, {0, 0, 0, door0}, {full, full}, classes),
      wall(
        "right-front",
        {-t, door1},
        {t, cab_end - door1},
        {0, door1, 0, cab_end},
        {full, full},
        classes
      ),
      wall("left", {cw, 0}, {t, cab_end}, {cw, 0, cw, cab_end}, {@low, @low}, classes)
    ]
  end

  # The glass of the windows of a passenger van, on the inner faces of the
  # wall of the door side and of the wall at the back (`@windows`). The top
  # of the wall at the back slopes down (the cut of the picture), so the
  # glass there stops under the cut.
  defp windows(size, model, camera) do
    case @windows[model] do
      nil -> []
      w -> side_windows(w, camera) ++ cab_window(size, w, camera) ++ rear_windows(size, w, camera)
    end
  end

  defp side_windows(%{side: side, z: {z0, z1}}, camera) do
    x = 0.3 * @m

    for {{y0, y1}, i} <- Enum.with_index(side, 1) do
      glass = [
        {x, y0 * @m, z0 * @m},
        {x, y1 * @m, z0 * @m},
        {x, y1 * @m, z1 * @m},
        {x, y0 * @m, z1 * @m}
      ]

      fixture("window-side-#{i}", [{glass, "i-glass-dark i-face"}], nil, camera)
    end
  end

  defp cab_window(size, %{z: {z0, z1}}, camera) do
    {x, y0, y1} =
      {0.3 * @m, (size.cargo_length + 4) * @m, (size.cargo_length + Layout.cab()) * @m}

    glass = [
      {x, y0, z0 * @m},
      {x, y1, z0 * @m},
      {x, y1 - 10 * @m, z1 * @m},
      {x, y0, z1 * @m}
    ]

    [fixture("window-cab", [{glass, "i-glass-dark i-face"}], nil, camera)]
  end

  defp rear_windows(size, %{rear: {w, z0, z1}}, camera) do
    {cw, full} = {size.cargo_width, size.cargo_height * @m}
    top = fn x -> min(z1 * @m, Cutaway.slope(x, {0, cw}, {full, @low}) - 2 * @m) end
    y = 0.3 * @m
    half = cw / 2

    for {id, x0} <- [{"door", (half - w) / 2}, {"driver", half + (half - w) / 2}],
        x1 = min(x0 + w, under(top, x0, x0 + w, z0 * @m)),
        x1 > x0 + 2 do
      glass = [
        {x0 * @m, y, z0 * @m},
        {x1 * @m, y, z0 * @m},
        {x1 * @m, y, top.(x1)},
        {x0 * @m, y, top.(x0)}
      ]

      fixture("window-rear-" <> id, [{glass, "i-glass-dark i-face"}], nil, camera)
    end
  end

  # The last x (inches) from x0 to x1 where the top is over the bottom z.
  defp under(top, x0, x1, z) do
    Enum.find(Enum.to_list(round(x1)..round(x0)//-1), x0, fn x -> top.(x) > z end)
  end

  # A wall: its box (inches), and its line for the order of the paint (as
  # the walls of the house). Then its height at its two ends along x
  # (meters), and its classes.
  defp wall(id, {x, y}, {w, d}, {lx0, ly0, lx1, ly1}, {h0, h1}, {material, top, camera}) do
    shape = Geometry.wedge({x * @m, y * @m, 0}, {w * @m, d * @m}, {h0, h1}, :x)
    [shade, lit, {corners, _top}] = Camera.faces(camera, shape, material)

    %{
      id: "van-wall-" <> id,
      kind: :wall,
      loose: false,
      box: {lx0 * @m, ly0 * @m, 0, lx1 * @m, ly1 * @m, max(h0, h1)},
      key: Camera.depth(camera, {(lx0 + lx1) / 2 * @m, (ly0 + ly1) / 2 * @m, 0}),
      polys: [shade, lit, {corners, top}]
    }
  end

  # The wheel wells over the rear axle, on each side of the cargo floor. They
  # paint before the items over them (a bed on the wells).
  defp wells(size, rear, camera) do
    w = div(size.cargo_width - size.wells, 2)
    y = rear - div(@well_d, 2)

    for {id, x} <- [{"right", 0}, {"left", size.cargo_width - w}] do
      fixture(
        "well-" <> id,
        solid(camera, {x * @m, y * @m, 0}, {w * @m, @well_d * @m, @well_h * @m}, "white"),
        -1.0,
        camera
      )
    end
  end

  # The seats of the driver (on the left side, near x = w) and of the
  # passenger, in the cab. A swivel seat (an item) takes the place of the
  # seat that it is on.
  defp seats(size, swivels, camera) do
    cargo = size.cargo_length

    for {id, x} <- [{"driver", size.cargo_width - 23}, {"passenger", 3}],
        plan = %{x: x, y: cargo + 6, w: 20, d: 22},
        not Enum.any?(swivels, fn {zone, item} ->
          Layout.overlap?(
            plan,
            Layout.item_box(%{
              item
              | at: %{x: zone.plan.x + item.at.x, y: zone.plan.y + item.at.y}
            })
          )
        end) do
      model = [
        {:box, {0, 0, 0}, {20 * @m, 22 * @m, 0.3}, "dark"},
        {:box, {0, 0, 0.3}, {20 * @m, 22 * @m, 0.12}, "gray"},
        {:box, {0, 0, 0.42}, {20 * @m, 5 * @m, 0.6}, "gray"}
      ]

      frame = %{at: {x * @m, (cargo + 6) * @m, 0}, turn: 0, camera: camera}
      polys = Shapes.placed_model(model, frame)

      fixture(
        "seat-" <> id,
        for({:poly, corners, class} <- polys, do: {corners, class}),
        nil,
        camera
      )
    end
  end

  # The front of the cab: the dash, and the steering wheel in front of the
  # driver.
  defp cab(size, camera) do
    {cw, dash} = {size.cargo_width, size.cargo_length + Layout.cab()}
    wheel = {(cw - 13) * @m, (dash - 4) * @m, 0.67}
    tilt = {0, -0.5, 0.866}

    [
      fixture(
        "dash",
        solid(camera, {0, dash * @m, 0}, {cw * @m, Layout.dash() * @m, 0.5}, "dark"),
        nil,
        camera
      ),
      fixture(
        "wheel",
        [
          {Geometry.circle(wheel, {1, 0, 0}, tilt, 0.19), "i-black"},
          {Geometry.circle(Geometry.add(wheel, {0, -0.01, 0.01}), {1, 0, 0}, tilt, 0.06),
           "i-gray-t"}
        ],
        nil,
        camera
      )
    ]
  end

  # The engine and the fenders of the engine bay, flat on its floor: so an
  # item in the bay always shows over them. The engine is a dark block at
  # the back of the bay, under the windshield. The fenders are the two
  # sides.
  defp engine_marks(%{x: x, y: y, w: w, d: d}) do
    flat = fn {x0, y0, x1, y1}, z, class ->
      {[
         {x0 * @m, y0 * @m, z},
         {x1 * @m, y0 * @m, z},
         {x1 * @m, y1 * @m, z},
         {x0 * @m, y1 * @m, z}
       ], class}
    end

    middle = x + w / 2

    [
      flat.({x, y, x + 4, y + d - 3}, 0.001, "i-white-t"),
      flat.({x + w - 4, y, x + w, y + d - 3}, 0.001, "i-white-t"),
      flat.({middle - 14, y + 3, middle + 14, y + 21}, 0.001, "i-dark-t"),
      flat.({middle - 11, y + 5, middle + 11, y + 18}, 0.002, "i-gray-t")
    ]
  end

  # The body under the engine bay, down to the frame. It is a slab: it
  # paints before the floor of the bay.
  defp engine_body(t, front, van, camera) do
    %{y: y0, w: cw} = Layout.engine_box(van)
    body = {(cw + 2 * t - 2) * @m, (front - y0) * @m, 0.16}
    solid(camera, {(-t + 1) * @m, y0 * @m, -0.16}, body, "white")
  end

  # The engine bay, open (`DIY.Layout.engine_box/1`): the lid of the hood
  # is on the layer of the roof. At the front, the grille and the lights go
  # up to the hood (`DIYWeb.Icon.VanShapes.hood_height/1`). Then the
  # bumper.
  defp engine_bay(t, front, van, camera) do
    %{w: cw} = Layout.engine_box(van)
    hood = max(0.25, Shapes.hood_height(van.params["model"]) - @floor * @m)

    [
      fixture(
        "grille",
        solid(
          camera,
          {(-t + 1) * @m, (front - 3) * @m, 0},
          {(cw + 2 * t - 2) * @m, 3 * @m, hood},
          "white"
        ) ++
          [
            {Geometry.on_plane(
               {(cw / 2 - 18) * @m, front * @m + 0.002, hood - 0.2},
               {1, 0, 0},
               {0, 0, 1},
               {0, 0},
               {36 * @m, 0.14}
             ), "i-black"}
          ] ++
          for(
            x <- [0, cw - 10],
            do:
              {Geometry.on_plane(
                 {x * @m, front * @m + 0.002, hood - 0.12},
                 {1, 0, 0},
                 {0, 0, 1},
                 {0, 0},
                 {10 * @m, 0.08}
               ), "i-bulb"}
          ),
        nil,
        camera
      ),
      fixture(
        "bumper",
        solid(camera, {-t * @m, front * @m, -0.3}, {(cw + 2 * t) * @m, 4 * @m, 0.16}, "dark"),
        nil,
        camera
      )
    ]
  end

  # A fixed part of the van as an object of the order of the paint. Its box
  # comes from its polygons. Its key is the depth of the middle of its box,
  # or a key.
  defp fixture(id, polys, key, camera) do
    points = Enum.flat_map(polys, &elem(&1, 0))
    {x0, x1} = points |> Enum.map(&elem(&1, 0)) |> Enum.min_max()
    {y0, y1} = points |> Enum.map(&elem(&1, 1)) |> Enum.min_max()
    {z0, z1} = points |> Enum.map(&elem(&1, 2)) |> Enum.min_max()

    %{
      id: "van-" <> id,
      kind: :fixture,
      loose: false,
      box: {x0, y0, z0, x1, y1, z1},
      key: key || Camera.depth(camera, {(x0 + x1) / 2, (y0 + y1) / 2, 0}),
      polys: polys
    }
  end

  # The faces of a box (meters) of a material of the icons.
  defp solid(camera, corner, size, material) do
    for {corners, class} <- Camera.faces(camera, Geometry.box(corner, size), "i-" <> material),
        do: {corners, class <> " i-face"}
  end

  ## The roof

  # The roof of the van over its floor: the zone of the roof on it, with its
  # items (the fan and the panels). The lid of the hood is up at the same
  # height, over the engine bay: so the engine bay shows open.
  defp roof_layer(van, size, zones, items, z, camera) do
    t = side(size)
    cab_end = size.cargo_length + Layout.cab()
    engine = Layout.engine_box(van)

    Cutaway.layer(%{id: "roof", name: "Roof of the van", z: z, camera: camera}, %{
      ground: [],
      low: [],
      slabs:
        solid(
          camera,
          {-t * @m, -t * @m, z - 0.08},
          {(size.cargo_width + 2 * t) * @m, (cab_end + t) * @m, 0.08},
          "white"
        ),
      rooms: Enum.map(zones, &Cutaway.floor(&1, z, "vroof", camera, true)),
      objects:
        [
          fixture(
            "hood-lid",
            solid(
              camera,
              {(-t + 1) * @m, engine.y * @m, z - 0.05},
              {(engine.w + 2 * t - 2) * @m, engine.d * @m, 0.05},
              "white"
            ),
            nil,
            camera
          )
        ] ++
          for(
            zone <- zones,
            item <- Map.get(items, zone.id, []),
            do: Cutaway.item_view(item, zone, z, camera)
          ),
      labels: Enum.map(zones, &Cutaway.label(&1, z, camera))
    })
  end
end
