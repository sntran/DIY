defmodule DIYWeb.VanPage do
  @moduledoc """
  The build of a camper van (`DIY.Van`). The page shows the inside of the
  van at scale (`DIYWeb.VanCutaway`). It shows the two budgets: the weight
  on each axle, and the days off the grid. It also shows the safety notes,
  and the power stations that go from the house to the van.

  The inside of the van is cut open, as the house on the page Rooms. A
  drag moves an item, also to a different zone. A tap on a zone chooses
  it: a zone that is not fixed has handles on its walls. A list of the
  zones and their items gives the same facts to a screen reader and to a
  keyboard.

  `?id=ID` chooses a van. `?item=ID` brings an item of the van (or the van
  itself, for its numbers) to the front, with its panel. It is the same
  stage and panel as for an item of the house
  (`DIYWeb.Inside.item_stage/1`). The
  first frame of an item of the van is from the camera of the van plan.
  `?add=ZONE` opens the list of the items for a zone. `?room=ZONE` chooses
  a zone (with `&sheet=zone`, its sheet).
  """
  use DIYWeb, :html

  alias DIY.{Build, Catalog, Layout, Van, VanSeats}
  alias DIYWeb.{Cutaway, Format, Icon, Inside, Scene}

  attr :build, :map, required: true
  attr :van_id, :string, default: nil
  attr :item, :string, default: nil
  attr :add, :string, default: nil
  attr :climate, :map, default: nil

  attr :item_error, :any,
    default: nil,
    doc: "the key of a number that is not valid, or `{:wire, id, key}`"

  attr :item_said, :string, default: nil, doc: "the new value after − or +, for a screen reader"
  attr :item_frames, :map, default: nil, doc: "the frames of the open item (`DIYWeb.Stage`)"
  attr :estimate, :map, required: true
  attr :price, :map, required: true
  attr :ha, :map, required: true
  attr :makers, :map, default: %{}, doc: "the direct links to the makers (`DIYWeb.MakerLink`)"
  attr :maker_control, :map, default: %{}, doc: "the controls of the stations of the makers"
  attr :scene, :map, required: true, doc: "the parts of the picture (`DIYWeb.Scene.van_parts/2`)"
  attr :view, :map, default: nil, doc: "the van cut open (`DIYWeb.VanCutaway.view/2`)"
  attr :room, :string, default: nil, doc: "the zone that the person chose"
  attr :sheet, :string, default: nil, doc: "\"zone\": the sheet of the chosen zone"
  attr :status, :string, default: nil, doc: "a text for a screen reader after a move"

  def page(assigns) do
    vans = Van.vans(assigns.build)
    van = Enum.find(vans, &(&1.id == assigns.van_id)) || List.first(vans)
    zones = if van, do: Build.zones(assigns.build, van.id), else: []

    assigns =
      assign(assigns,
        vans: vans,
        van: van,
        zone: Enum.find(zones, &(&1.id == assigns.room and &1.plan != nil)),
        weight: van && Van.weight(assigns.build, van),
        power: van && Van.power(assigns.build, van, assigns.climate),
        temps: %{1 => temp(assigns.climate, 1), 7 => temp(assigns.climate, 7)}
      )

    ~H"""
    <section id="van" class="space-y-4">
      <.link
        :if={@van}
        patch={~p"/inside?#{[item: @van.id]}"}
        id="van-back"
        class="btn btn-ghost btn-sm -ml-2"
      >
        <.icon name="hero-arrow-left" class="size-4" /> The van in the rooms
      </.link>
      <h1 class="text-xl font-bold">Van</h1>

      <p :if={is_nil(@van)} id="no-van" class="text-sm">
        No van yet. A camper van goes in the driveway or the garage: add it there.
        <.link patch={~p"/inside"} class="link">Go to the rooms</.link>
      </p>

      <%= if @van do %>
        <nav :if={length(@vans) > 1} aria-label="The vans" class="flex flex-wrap gap-1">
          <.link
            :for={{v, i} <- Enum.with_index(@vans, 1)}
            patch={~p"/van?#{[id: v.id]}"}
            class={["btn btn-sm", if(v.id == @van.id, do: "btn-primary", else: "btn-ghost")]}
            aria-current={v.id == @van.id && "page"}
            aria-label={"Van #{i}: #{model_name(v)}"}
          >
            Van {i}
          </.link>
        </nav>

        <div class="flex items-center justify-between gap-2">
          <p class="text-sm">{model_name(@van)}</p>
          <.link patch={~p"/van?#{[id: @van.id, item: @van.id]}"} id="van-numbers" class="btn btn-sm">
            The numbers of the van
          </.link>
        </div>
        <p :if={@van.typical} class="alert alert-warning text-sm">
          {if @van.params["model"] == "other",
            do:
              "The app does not have the numbers of this van: the numbers now are of the last model. Check them on the label in the door frame.",
            else: "These numbers are typical of the model. Check them on the label in the door frame."}
        </p>

        <div id="van-picture" class="overflow-hidden rounded-box">
          <Scene.van id="van-scene" parts={@scene} />
        </div>

        <.seats :if={VanSeats.passenger?(@van)} van={@van} />
        <.plan
          :if={@view}
          build={@build}
          van={@van}
          view={@view}
          zone={@zone}
          status={@status}
          temps={@temps}
        />
        <.side :if={@view} build={@build} van={@van} />
        <.weight weight={@weight} />
        <.power power={@power} hours={@van.params["drive_hours"]} />
        <.notes warnings={Van.warnings(@build, @van)} />
        <.stations build={@build} van={@van} />

        <Inside.item_stage
          :if={@item && @item_frames && match?({:ok, _}, van_item(@build, @van, @item))}
          frames={@item_frames}
          close={~p"/van?#{[id: @van.id]}"}
          build={@build}
          van={@van}
          item={elem(van_item(@build, @van, @item), 1)}
          numbers={numbers(elem(van_item(@build, @van, @item), 1), @van, @temps)}
          estimate={@estimate}
          price={@price}
          error={@item_error}
          said={@item_said}
          ha={@ha}
          unit={@makers != %{} && DIYWeb.MakerLink.station(assigns, @item)}
          unit_choices={Inside.unit_choices(assigns, @item)}
        />
        <.add_sheet
          :if={@add && match?(%{}, Enum.find(Build.zones(@build, @van.id), &(&1.id == @add)))}
          van={@van}
          zone={Enum.find(Build.zones(@build, @van.id), &(&1.id == @add))}
        />
        <.zone_sheet :if={@zone && @sheet == "zone" && movable?(@zone)} van={@van} zone={@zone} />
      <% end %>
    </section>
    """
  end

  defp model_name(van), do: van |> model() |> elem(1)
  defp source(van), do: van |> model() |> elem(3)
  defp model(van), do: List.keyfind(Catalog.van_models(), van.params["model"], 0)

  # The van itself, or an item in a zone of the van.
  defp van_item(_build, %{id: id} = van, id), do: {:ok, van}

  defp van_item(build, van, id) do
    case Enum.find(Van.items(build, van.id), fn {_zone, item} -> item.id == id end) do
      {_zone, item} -> {:ok, item}
      nil -> {:error, :item}
    end
  end

  attr :van, :map, required: true

  # The seats in the back of a passenger van (`DIY.VanSeats`). A tap on a
  # layout puts the seats of the layout in their rows. Each seat has its
  # row, or Out. A row with no room for a seat does not take it.
  defp seats(assigns) do
    assigns =
      assign(assigns,
        count: VanSeats.count(assigns.van),
        layout: VanSeats.layout(assigns.van),
        rows: VanSeats.rows_of(assigns.van)
      )

    ~H"""
    <div id="van-seats" class="card card-border p-4 space-y-3">
      <div class="flex items-baseline justify-between gap-2">
        <h2 class="text-lg font-bold">Seats</h2>
        <p id="van-seat-count" class="text-sm">
          <span class="text-2xl font-bold">{@count}</span> with belts
        </p>
      </div>
      <div class="grid grid-cols-2 sm:grid-cols-4 gap-2">
        <button
          :for={{count, rows} <- VanSeats.layouts()}
          type="button"
          id={"van-layout-#{count}"}
          phx-click="van_layout"
          phx-value-van={@van.id}
          phx-value-count={count}
          aria-pressed={to_string(@layout == count)}
          aria-label={"#{count} seats"}
          class={[
            "btn h-auto flex-col gap-1 p-2",
            if(@layout == count, do: "btn-primary", else: "btn-ghost border-base-300")
          ]}
        >
          <.seat_map van={layout_van(@van, rows)} />
          <span class="text-base font-bold">{count}</span>
        </button>
      </div>
      <ul class="space-y-2" aria-label="Each seat">
        <li
          :for={seat <- VanSeats.seats()}
          id={"van-seat-#{seat.key}"}
          class="flex flex-wrap items-center justify-between gap-2"
        >
          <span class="text-sm leading-tight">{seat.name}</span>
          <span class="join" role="group" aria-label={"Row of the bench: #{seat.name}"}>
            <button
              :for={row <- VanSeats.rows() ++ ["out"]}
              type="button"
              phx-click="van_seat"
              phx-value-van={@van.id}
              phx-value-seat={seat.key}
              phx-value-row={row}
              aria-pressed={to_string(@rows[seat.key] == row)}
              aria-label={if row == "out", do: "Out of the van", else: "Row #{row}"}
              disabled={@rows[seat.key] != row and not VanSeats.fits?(@van, seat.key, row)}
              class={[
                "btn btn-sm join-item",
                @rows[seat.key] == row && "btn-primary"
              ]}
            >
              {if row == "out", do: "Out", else: row}
            </button>
          </span>
        </li>
      </ul>
    </div>
    """
  end

  defp layout_van(van, rows),
    do: %{van | params: Map.merge(van.params, VanSeats.layout_values(rows))}

  attr :van, :map, required: true

  # A small plan of a passenger van from above, with its seats: the front
  # at the left, and the side of the door at the top.
  defp seat_map(assigns) do
    size = Catalog.van_size(assigns.van.params["model"])
    long = size.cargo_length + Layout.cab()
    assigns = assign(assigns, long: long, wide: size.cargo_width, cargo: size.cargo_length)

    ~H"""
    <svg viewBox={"-3 -3 #{@long + 6} #{@wide + 6}"} class="w-full h-auto" aria-hidden="true">
      <rect x="0" y="0" width={@long} height={@wide} rx="6" class="fill-base-200 stroke-base-300" />
      <rect
        :for={x <- [3, @wide - 23]}
        x={@long - @cargo - 28}
        y={x}
        width="22"
        height="20"
        rx="3"
        class="fill-base-content/40"
      />
      <rect
        :for={p <- VanSeats.placed(@van)}
        x={@long - p.y - p.d}
        y={p.x}
        width={p.d}
        height={p.w}
        rx="3"
        class="fill-base-content/70"
      />
    </svg>
    """
  end

  attr :build, :map, required: true
  attr :van, :map, required: true

  # The van from its side, with the front at the left (as the plan): the
  # height of each item over the floor. The seats are gray. An item on the
  # roof of the van is over the roof. A list gives the same facts to a
  # screen reader.
  defp side(assigns) do
    size = Catalog.van_size(assigns.van.params["model"])
    long = size.cargo_length + Layout.cab()
    high = size.cargo_height
    parts = side_parts(assigns.build, assigns.van, high)
    # Room over the roof for the items on it.
    over = parts |> Enum.map(&(&1.z + &1.h - high)) |> Enum.max(fn -> 0 end) |> max(0)

    assigns =
      assign(assigns,
        long: long,
        high: high,
        top: high + over + 6,
        cargo: size.cargo_length,
        rear: Van.axles(assigns.van).rear,
        seats: side_seats(assigns.van, size),
        parts: parts,
        ground: size.height + over
      )

    ~H"""
    <div id="van-side" class="card card-border p-4 space-y-2">
      <h2 class="text-lg font-bold">Side view</h2>
      <svg
        viewBox={"-14 -4 #{@long + 18} #{@top + 8}"}
        class="w-full h-auto"
        aria-hidden="true"
      >
        <rect
          x="0"
          y={@top - @high}
          width={@long}
          height={@high}
          class="fill-base-200 stroke-base-300"
        />
        <rect x="0" y={@top - @high} width={@long - @cargo} height={@high} class="fill-base-300/50" />
        <rect
          x={@long - @rear - 17}
          y={@top - 11}
          width="34"
          height="11"
          rx="3"
          class="fill-base-300"
        />
        <g
          :for={z <- Enum.filter([12, 24, 36, 48, 60, 72], &(&1 < @high))}
          class="text-base-content/50"
        >
          <line x1="-3" x2={@long} y1={@top - z} y2={@top - z} class="stroke-base-content/10" />
          <text x="-4" y={@top - z + 1.5} font-size="4.5" text-anchor="end" fill="currentColor">
            {z}
          </text>
        </g>
        <rect
          :for={{y, d, h} <- @seats}
          x={@long - y - d}
          y={@top - h}
          width={d}
          height={h}
          rx="2"
          class="fill-base-content/30"
        />
        <g :for={part <- @parts} id={"van-side-#{part.id}"}>
          <rect
            x={@long - part.y - part.d}
            y={@top - part.z - part.h}
            width={part.d}
            height={part.h}
            rx="1.5"
            class="fill-primary/25 stroke-primary"
            stroke-width="0.6"
          />
        </g>
        <g :for={part <- @parts} aria-hidden="true">
          <circle
            cx={@long - part.y - part.d + 4.5}
            cy={@top - part.z - part.h + 4.5}
            r="3.6"
            class="fill-primary"
          />
          <text
            x={@long - part.y - part.d + 4.5}
            y={@top - part.z - part.h + 6}
            font-size="4.5"
            text-anchor="middle"
            class="fill-primary-content font-bold"
          >
            {part.n}
          </text>
        </g>
        <text x="2" y={@top - @high - 1.5} font-size="4.5" class="fill-base-content/60">
          Front
        </text>
      </svg>
      <p id="van-side-top" class="text-sm">
        The top of the van is {Inside.feet(@ground)} over the ground.
      </p>
      <ol id="van-side-list" class="grid grid-cols-1 sm:grid-cols-2 gap-x-4 gap-y-1 text-sm">
        <li :for={part <- Enum.sort_by(@parts, & &1.n)} class="flex items-center gap-2">
          <span class="badge badge-primary badge-sm" aria-hidden="true">{part.n}</span>
          <span class="flex-1">{part.name}</span>
          <span class="tabular-nums" aria-label={"#{part.z} to #{part.z + part.h} in over the floor"}>
            {if part.z > 0, do: "#{part.z}–"}{part.z + part.h} in
          </span>
        </li>
      </ol>
    </div>
    """
  end

  # The seats from the side: `{y, d, height}` in inches. The seats of the
  # cab are 40 in high (as on the plan), and so are the seats in the back.
  defp side_seats(van, size) do
    cab = [{size.cargo_length + 6, 22, 40}]
    cab ++ for p <- VanSeats.placed(van), do: {p.y - 3, p.d + 3, 40}
  end

  # The items of the van from the side: the place of each one along the
  # van, its bottom over the floor and its height (inches). An item of the
  # roof is on the roof. The shell has no place.
  defp side_parts(build, van, high) do
    for zone <- Build.zones(build, van.id),
        zone.plan != nil and zone.place != :engine,
        item <- Build.items_in(build, zone.id) do
      {_w, _d, h} = Layout.size(item)
      {_ew, ed} = Layout.extent(item)
      z = if zone.place == :van_roof, do: high, else: 0
      z = z + Catalog.lift(item.type)

      %{
        id: item.id,
        name: Catalog.name(item),
        y: zone.plan.y + item.at.y,
        d: ed,
        z: z,
        h: h
      }
    end
    # A number for each item from the front, and the tall items paint
    # first, so that an item under a bed shows on it.
    |> Enum.sort_by(&(-&1.y))
    |> Enum.with_index(1)
    |> Enum.map(fn {part, n} -> Map.put(part, :n, n) end)
    |> Enum.sort_by(&(-&1.h))
  end

  attr :weight, :map, required: true

  # The weight budget: the van in all, and each axle.
  defp weight(assigns) do
    ~H"""
    <div id="van-weight" class="card card-border p-4 space-y-2">
      <h2 class="text-lg font-bold">Weight</h2>
      <.bar id="weight-total" label="In all" value={@weight.total} limit={@weight.gvwr} />
      <.bar id="weight-front" label="Front axle" value={@weight.front} limit={@weight.front_gawr} />
      <.bar id="weight-rear" label="Rear axle" value={@weight.rear} limit={@weight.rear_gawr} />
      <p :if={@weight.payload > 0} class="text-sm">
        The van can take {lb(@weight.payload)} (its rating, less its empty weight of {lb(
          @weight.empty
        )}). The build, the people and the gear take {lb(@weight.load)}: {left(@weight)}
      </p>
      <p :if={@weight.payload <= 0} class="alert alert-warning text-sm">
        The empty weight ({lb(@weight.empty)}) is not less than the rating ({lb(@weight.gvwr)}). Check the numbers of the van.
      </p>
      <p :if={@weight.front_gawr == 0 or @weight.rear_gawr == 0} class="text-xs">
        The app does not know the rating of an axle of this model: give it from the label in the door frame.
      </p>
      <details class="text-sm">
        <summary class="cursor-pointer">The weight of each zone</summary>
        <ul class="list-disc pl-5">
          <li :for={{zone, pounds} <- @weight.zones}>
            {Keyword.fetch!(Catalog.zones(), zone)}: {lb(pounds)}
          </li>
        </ul>
        <p class="text-xs opacity-80">
          The people sit at the middle of the cab, and the gear is at the middle of the bed. The place of each item on the plan of the van gives its weight on each axle. A truck scale gives the real weight of each axle.
        </p>
      </details>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :float, required: true
  attr :limit, :integer, required: true

  defp bar(assigns) do
    ~H"""
    <div id={@id} class="text-sm">
      <div class="flex justify-between">
        <span>{@label}</span>
        <span class={[(@limit > 0 and @value > @limit) && "font-bold"]}>
          {lb(@value)}{if @limit > 0, do: " of #{lb(@limit)}"}{if @limit > 0 and @value > @limit,
            do: ": over"}
        </span>
      </div>
      <progress
        :if={@limit > 0}
        class={[
          "progress w-full",
          if(@value > @limit, do: "progress-error", else: "progress-primary")
        ]}
        value={min(@value, @limit)}
        max={@limit}
        aria-label={"#{@label}: #{lb(@value)} of #{lb(@limit)}"}
      ></progress>
    </div>
    """
  end

  attr :power, :map, default: nil
  attr :hours, :any, default: 0, doc: "the hours that the person drives in one day"

  # The power budget: the days off the grid in each month.
  defp power(assigns) do
    ~H"""
    <div id="van-power" class="card card-border p-4 space-y-2">
      <h2 class="text-lg font-bold">Power</h2>
      <p :if={is_nil(@power)} class="text-sm opacity-70">
        The power shows when the app has the weather of your place.
      </p>
      <%= if @power do %>
        <p class="text-sm">
          {if @power.storage > 0, do: "The batteries keep #{Format.int(@power.storage)} Wh. "}{days_text(
            @power.months
          )}
        </p>
        <p
          :if={@hours > 0 and hd(@power.months).drive == 0}
          id="van-no-engine"
          class="text-sm"
        >
          You drive {Format.value(@hours)} h in one day, but the engine gives no power: the van has no alternator charger (DC-DC) and no second alternator. Add a charger in the cab or in the electrical bay. Or add a second alternator in the engine bay.
        </p>
        <div class="overflow-x-auto" tabindex="0" role="region" aria-label="The power of each month">
          <table class="table table-xs" id="van-months">
            <thead>
              <tr>
                <th>Month</th>
                <th class="text-right">Use</th>
                <th class="text-right">Sun</th>
                <th class="text-right">Engine</th>
                <th class="text-right">Days off grid</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={m <- @power.months}>
                <td>{String.slice(m.name, 0, 3)}</td>
                <td class="text-right">{Format.int(m.use)}</td>
                <td class="text-right">{Format.int(m.sun)}</td>
                <td class="text-right">{Format.int(m.drive)}</td>
                <td class="text-right">{days(m.days)}</td>
              </tr>
            </tbody>
          </table>
        </div>
        <p class="text-xs opacity-80">
          Wh in one day. The sun and the temperature come from NASA POWER at your house. A trip to a different place has a different sun and temperature. A 12 V fridge uses more in the heat. The panels give 80% of their watts in full sun. The engine: the amps of the alternator charger and of the second alternator at the voltage of the batteries (12.8 V for each 12 V), for the hours that you drive. A lithium battery gives 90% of its label, a lead acid battery 50%, and a power station 95%. An item on an outlet of 120 V loses 10% in the inverter. The app does not count the loss of the outlets of a station.
        </p>
      <% end %>
    </div>
    """
  end

  defp days_text([%{days: nil} | _]), do: "The van has no battery yet."

  defp days_text(months) do
    if Enum.all?(months, &(&1.days == :unlimited)),
      do: "The sun and the engine give more than the van uses: no limit off the grid.",
      else: fewest(months)
  end

  defp fewest(months) do
    low = Enum.min_by(months, &if(&1.days == :unlimited, do: :infinity, else: &1.days))

    if Enum.all?(months, &(&1.days == low.days)),
      do: "Off the grid: #{days(low.days)}, in any month of the year.",
      else: "Off the grid: #{days(low.days)} in #{low.name}. No month gives fewer days."
  end

  defp left(%{payload: payload, load: load}) when payload >= load,
    do: "#{lb(payload - load)} is left."

  defp left(%{payload: payload, load: load}),
    do: "#{lb(load - payload)} more than the van can take."

  # The mean temperature outside in a month (°F), or nil with no weather.
  defp temp(nil, _month), do: nil
  defp temp(climate, month), do: climate.months[month].t

  # The numbers of an item of the van on its panel: its weight, and its Wh
  # in a day of July and of January. An item with no use has no Wh. The van itself has
  # the part of an item of the house.
  defp numbers(%{id: id}, %{id: id}, _temps), do: []

  defp numbers(item, _van, temps) do
    [lb(Van.weight(item))] ++
      for month <- [7, 1], wh = Van.wh_day(item, month, temps[month]), wh > 0 do
        "#{Format.int(wh)} Wh in a day of #{Enum.at(DIY.Estimate.month_names(), month - 1)}#{if temps[month], do: " (#{round(temps[month])} °F)"}"
      end
  end

  defp days(nil), do: "–"
  defp days(:unlimited), do: "no limit"
  defp days(days) when days >= 30, do: "30 days or more"
  defp days(days), do: "#{:erlang.float_to_binary(days / 1, decimals: 1)} days"

  attr :warnings, :list, required: true

  # The safety notes, where they apply.
  defp notes(assigns) do
    ~H"""
    <div :if={@warnings != []} id="van-notes" class="space-y-2">
      <h2 class="text-lg font-bold">Safety</h2>
      <div :for={warning <- @warnings} class="alert alert-warning text-sm">
        <span>{note(warning)}</span>
      </div>
    </div>
    """
  end

  defp note({:fuse, %{params: p}, n}),
    do:
      "Battery #{n} (#{p["ah"]} Ah, #{p["volts"]} V) has no fuse near its positive post. Put a fuse there. The ABYC standard E-11 for boats, which many van builders use, puts it within 7 inches of the battery. A short circuit with no fuse can start a fire. Then mark the battery: \"It has a fuse near its positive post\"."

  defp note(:air),
    do:
      "A stove or a heater that burns fuel needs fresh air. Open a window or a vent when it burns."

  defp note(:co),
    do: "A stove or a heater that burns fuel makes carbon monoxide. Add a carbon monoxide alarm."

  defp note(:heater),
    do:
      "Put the diesel heater so that it takes its air from outside the van, and sends its gas out."

  defp note({:output, load, output}),
    do:
      "The items on 120 V need #{Format.int(load)} W, and the inverters and the stations give #{Format.int(output)} W. Use a larger inverter, or use fewer items at the same time."

  defp note(:propane),
    do:
      "Propane and butane are heavier than air: put the propane alarm low, near the floor, and keep the tank in a box with a vent to the outside."

  defp note(:inverter),
    do:
      "An item on an outlet of 120 V needs an inverter or a power station. Add one to the electrical bay."

  defp note({:hot, %{params: p}}),
    do:
      "The alternator charger of #{p["amps"]} A is in the engine bay, but it is not made for it. The heat under the hood can stop it. Move it to the cab or the electrical bay, or use a charger for the engine bay. Then mark it: \"It is made for the engine bay\". The best place in the engine bay is in front of the radiator, behind the grille."

  defp note(:no_battery),
    do: "The items of the van use power, and the van has no battery and no power station."

  attr :build, :map, required: true
  attr :van, :map, required: true
  attr :view, :map, required: true
  attr :zone, :map, default: nil
  attr :status, :string, default: nil
  attr :temps, :map, default: %{}, doc: "the mean temperature (°F) of January and July"

  # The inside of the van, cut open: the plan of its zones and its items
  # (the hook Plan). Then the bar of the chosen zone, and the list.
  defp plan(assigns) do
    ~H"""
    <div class="space-y-1">
      <h2 class="text-lg font-bold">Inside the van</h2>
      <div id={"van-plan-#{@van.id}"} phx-hook="Plan" class="space-y-2">
        <div class="flex items-center gap-2 overflow-x-auto pb-1">
          <button
            :for={level <- Enum.reverse(@view.levels)}
            type="button"
            data-focus={level.id}
            class="btn btn-sm btn-ghost shrink-0 px-2 aria-pressed:bg-base-300 aria-pressed:shadow-[inset_0_-3px_0_var(--color-base-content)]"
          >
            {level.name}
          </button>
        </div>
        <div class="relative h-[min(60dvh,95vw)] overflow-hidden rounded-box border border-base-300">
          <Cutaway.cutaway view={@view} selected={@zone && @zone.id} />
          <Inside.zoom all="Show all the van" />
        </div>
        <.zone_bar :if={@zone} van={@van} zone={@zone} build={@build} />
        <.shell build={@build} van={@van} />
        <details id="van-sources" class="text-xs">
          <summary class="cursor-pointer opacity-70">Where the numbers come from</summary>
          <div class="space-y-1 pt-1 opacity-80">
            <p :if={@van.typical and source(@van)} id="van-source">
              The numbers of the model: {source(@van)} A truck scale gives the weight of each axle.
            </p>
            <p id="van-size-source">
              The sizes of the model: {Catalog.van_size(@van.params["model"]).source} The depth of the cab ({Inside.feet(
                DIY.Layout.cab()
              )}) and the thickness of the doors at the back ({Inside.feet(Van.doors())}) are guesses of the app. The places of the seats, the dash and the wheel wells are for the picture only.
            </p>
          </div>
        </details>
        <.list build={@build} van={@van} temps={@temps} />
        <p id="plan-status" class="sr-only" aria-live="polite">{@status}</p>
      </div>
    </div>
    """
  end

  attr :build, :map, required: true
  attr :van, :map, required: true

  # The shell of the van has no place on the plan. Its items (the
  # insulation, the walls and the floor) are the materials of the picture.
  # A tap can open them and add one.
  defp shell(assigns) do
    assigns = assign(assigns, :zone, Build.zone(assigns.build, assigns.van.id, :shell))

    ~H"""
    <div id="van-shell" class="card card-border p-3 space-y-2">
      <div class="flex items-center justify-between gap-2">
        <h3 class="font-semibold">{@zone.name}</h3>
        <.link
          patch={~p"/van?#{[id: @van.id, add: @zone.id]}"}
          id="shell-add"
          class="btn btn-sm"
          aria-label={"Add an item to #{@zone.name}"}
        >
          <.icon name="hero-plus" class="size-4" /> Item
        </.link>
      </div>
      <p class="text-xs opacity-80">The insulation, the walls and the floor of the van.</p>
      <ul :if={Build.items_in(@build, @zone.id) != []} class="flex flex-wrap gap-2">
        <li :for={item <- Build.items_in(@build, @zone.id)}>
          <.link
            patch={~p"/van?#{[id: @van.id, item: item.id]}"}
            id={"shell-item-#{item.id}"}
            class="btn btn-sm btn-ghost"
          >
            <Icon.item type={item.type} class="size-5" /> {Catalog.name(item)} · {lb(Van.weight(item))}
          </.link>
        </li>
      </ul>
    </div>
    """
  end

  # The cab, the engine bay and the roof of a van do not move
  # (`DIY.Build.move_room/4`).
  defp movable?(zone), do: not Layout.fixed?(zone)

  # A zone with a name that a person may not know: what it is.
  defp zone_note(:galley), do: "The kitchen of the van · "
  defp zone_note(:bay), do: "The batteries and the chargers · "
  defp zone_note(:engine), do: "Under the hood · "
  defp zone_note(_place), do: nil

  attr :van, :map, required: true
  attr :zone, :map, required: true
  attr :build, :map, required: true

  # The bar of the chosen zone: its name, its size, and its buttons.
  defp zone_bar(assigns) do
    ~H"""
    <div id="zone-bar" class="card card-border bg-base-100 p-3 gap-2">
      <div class="flex items-center gap-2">
        <div class="grow min-w-0">
          <p class="font-semibold truncate">{@zone.name}</p>
          <p class="text-xs opacity-70">
            {zone_note(@zone.place)}{Inside.feet(@zone.plan.w)} by {Inside.feet(@zone.plan.d)}{if not movable?(
                                                                                                    @zone
                                                                                                  ),
                                                                                                  do:
                                                                                                    ". It stays where it is."}
          </p>
        </div>
        <.link
          patch={~p"/van?#{[id: @van.id, add: @zone.id, room: @zone.id]}"}
          id="bar-add"
          class="btn btn-sm btn-primary"
          aria-label={"Add an item to #{@zone.name}"}
        >
          <.icon name="hero-plus" class="size-4" /> Item
        </.link>
        <.link
          :if={movable?(@zone)}
          patch={~p"/van?#{[id: @van.id, room: @zone.id, sheet: "zone"]}"}
          id="bar-change"
          class="btn btn-sm"
        >
          Change
        </.link>
        <.link
          patch={~p"/van?#{[id: @van.id]}"}
          class="btn btn-sm btn-ghost btn-square"
          aria-label="Close"
        >
          <.icon name="hero-x-mark" class="size-4" />
        </.link>
      </div>
      <Inside.moves
        :if={movable?(@zone)}
        id="move-room"
        event="nudge_room"
        target={@zone.id}
        step={6}
        what="the zone"
        van
        blocked={Inside.blocked(@build, @zone.id, 6, true)}
      />
    </div>
    """
  end

  attr :van, :map, required: true
  attr :zone, :map, required: true

  # The sheet of a zone: its size in feet. The zone stays in the van.
  defp zone_sheet(assigns) do
    ~H"""
    <Inside.sheet
      id="zone-sheet"
      title={@zone.name}
      close={~p"/van?#{[id: @van.id, room: @zone.id]}"}
    >
      <form id={"size-#{@zone.id}"} phx-submit="room_size" class="space-y-2">
        <input type="hidden" name="room_id" value={@zone.id} />
        <p class="text-sm font-semibold">Size, in feet</p>
        <div class="flex items-end gap-2">
          <label :for={
            {key, label, inches} <- [
              {"w", "Across the van", @zone.plan.w},
              {"d", "Along the van", @zone.plan.d}
            ]
          }>
            <span class="text-xs">{label}</span>
            <input
              name={key}
              type="number"
              step="any"
              min="2"
              inputmode="decimal"
              value={Format.value(Float.round(inches / 12, 2))}
              class="input input-sm w-24"
            />
          </label>
          <button class="btn btn-sm">Set the size</button>
        </div>
        <p class="text-xs opacity-70">
          The walls at the front move. The zone stays in the van, and it does not go over a different zone.
        </p>
      </form>
    </Inside.sheet>
    """
  end

  attr :build, :map, required: true
  attr :van, :map, required: true
  attr :temps, :map, default: %{}

  # The zones and their items, as a list: for a screen reader, and for a
  # keyboard (it shows when it has the focus). The arrow keys move an item
  # or a zone (the hook Plan).
  defp list(assigns) do
    assigns = assign(assigns, :zones, Build.zones(assigns.build, assigns.van.id))

    ~H"""
    <section
      id="van-list"
      aria-label="The zones and their items"
      class="sr-only focus-within:not-sr-only focus-within:card focus-within:card-border focus-within:p-3"
    >
      <p class="text-sm">
        The arrow keys move the item or the zone that has the focus: 6 inches, or 2 feet with Shift. On the plan, the cab is at the left, and the right side of the van is at the top. The Left key moves it to the front of the van, and the Up key to its right side.
      </p>
      <ul>
        <li :for={zone <- @zones} id={"zone-#{zone.id}"}>
          <h3>
            {zone.name}{if zone.plan,
              do: " (#{Inside.feet(zone.plan.w)} across, #{Inside.feet(zone.plan.d)} along the van)"}
          </h3>
          <ul>
            <li :if={zone.plan}>
              <.link
                patch={~p"/van?#{[id: @van.id, room: zone.id]}"}
                id={"choose-#{zone.id}"}
                data-nudge-room={movable?(zone) && zone.id}
                class="link"
              >
                Choose {zone.name}
              </.link>
            </li>
            <li :for={item <- Build.items_in(@build, zone.id)}>
              <.link
                patch={~p"/van?#{[id: @van.id, item: item.id]}"}
                id={"van-item-#{item.id}"}
                data-nudge={item.at && item.id}
                class="link"
              >
                {Catalog.name(item)}: {lb(Van.weight(item))}{if Van.wh_day(item, 7, @temps[7]) > 0,
                  do: ", #{Format.int(Van.wh_day(item, 7, @temps[7]))} Wh in a day of July"}
              </.link>
            </li>
            <li>
              <.link
                patch={~p"/van?#{[id: @van.id, add: zone.id]}"}
                id={"add-#{zone.id}"}
                class="link"
                aria-label={"Add an item to #{zone.name}"}
              >
                Add an item
              </.link>
            </li>
          </ul>
        </li>
      </ul>
    </section>
    """
  end

  attr :build, :map, required: true
  attr :van, :map, required: true

  # The power stations of the house that can go in the van, and back: the
  # house loses their capacity while the van has them.
  defp stations(assigns) do
    assigns = assign(assigns, :stations, Van.stations(assigns.build))

    ~H"""
    <div
      :if={@stations.at_home != [] or @stations.away != []}
      id="van-stations"
      class="card card-border p-4 space-y-2"
    >
      <h2 class="text-lg font-bold">Stations of the house</h2>
      <p class="text-sm">
        A power station can go from the house to the van for a trip. While it is in the van, the house does not have it.
      </p>
      <ul class="space-y-1 text-sm">
        <li :for={station <- @stations.at_home} class="flex items-center justify-between gap-2">
          <span>{station_name(station)}, at home</span>
          <button
            type="button"
            phx-click="take_to_van"
            phx-value-item={station.id}
            phx-value-van={@van.id}
            class="btn btn-xs"
            aria-label={"Take it in this van: #{station_name(station)}"}
          >
            Take it in this van
          </button>
        </li>
        <li :for={{station, van} <- @stations.away} class="flex items-center justify-between gap-2">
          <span>
            {station_name(station)}, {if van.id == @van.id, do: "in this van", else: "in another van"}
          </span>
          <button
            type="button"
            phx-click="bring_home"
            phx-value-item={station.id}
            class="btn btn-xs"
            aria-label={"Bring it home: #{station_name(station)}"}
          >
            Bring it home
          </button>
        </li>
      </ul>
    </div>
    """
  end

  attr :van, :map, required: true
  attr :zone, :map, required: true

  # The kinds of items that can go in a zone.
  defp add_sheet(assigns) do
    assigns = assign(assigns, :kinds, Catalog.kinds_for(assigns.zone.place))

    ~H"""
    <Inside.sheet id="add-sheet" title={"Add to #{@zone.name}"} close={~p"/van?#{[id: @van.id]}"}>
      <ul class="grid grid-cols-2 gap-2">
        <li :for={kind <- @kinds}>
          <button
            type="button"
            id={"add-#{kind.type}"}
            phx-click="add_item"
            phx-value-room={@zone.id}
            phx-value-type={kind.type}
            class="btn btn-block justify-start h-auto py-2 text-left"
          >
            <Icon.item type={kind.type} class="size-8" /> {kind.name}
          </button>
        </li>
      </ul>
    </Inside.sheet>
    """
  end

  defp lb(pounds), do: "#{Format.int(pounds)} lb"

  defp station_name(%{params: p} = station),
    do:
      "#{Catalog.name(station)} (#{Format.value(Float.round(p["kwh"] + p["extra_kwh"], 3))} kWh)"
end
