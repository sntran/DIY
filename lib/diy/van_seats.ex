defmodule DIY.VanSeats do
  @moduledoc """
  The seats in the back of a passenger van: the benches and the single
  seat of the Ford Transit 350 passenger van, 148 in, high roof (12 seats).
  The person takes a seat out, puts it back, or puts it in a different
  row. The seats in front (the driver and the passenger) are in the cab
  (`DIYWeb.VanCutaway`).

  Each seat is a parameter of the van: its row (`"2"`, `"3"` or `"4"`), or
  `"out"` when it is out of the van. The app puts each seat across its
  row (`placed/1`).

  ## The sizes

  - The seats: the 3-seat bench is 54 by 22 in. The 2-seat benches are
    36 in and 31 in wide, and 20.5 in deep. The single seat is 16 by 20 in
    (Ford Transit USA Forum, "3-2-3 rear seat configuration ideas" and
    "2 person seat 32 vs 36"; Truck Seat Warehouse). The two 31 in benches
    are not the same: each has its legs for its side.
  - The rows: the back of the seats of row 2 is 107.1 in from the doors at
    the back, and row 3 is at 76.2 in (Auto123, the cargo length from the
    floor to each seat). Ford gives no number for row 4: the app puts it
    31 in behind row 3, as far as row 3 is from row 2.
  - The room across each row at the hips: 69.6 in (row 2), 67.3 in (row 3)
    and 68.0 in (row 4) (Cornerstone Ford, 2025 Transit interior).
  - The factory places of the seats: the 3-seat bench is against the wall
    of the driver in row 2. The 36 in bench and the 31 in bench of the
    driver side are against that wall. The 31 in bench of the door side is
    next to it, in the middle. The single seat is against the wall of the
    door in row 3, so the aisle of row 3 is 15 in.

  The empty weight of the van has the seats in it. The app does not know
  the weight of each seat (no source), so a seat that is out does not
  change the weight.
  """

  # The model of the van with these seats.
  @model "transit_148_passenger"

  # The middle of the van across, in inches from the side of the door. The
  # cargo area of the model is 70 in wide (`DIY.Catalog.van_size/1`).
  @middle 35.0

  # The rows: the back of the seats (y, inches from the doors at the back)
  # and the room across the row at the hips (inches).
  @rows %{
    "2" => %{y: 107.1, room: 69.6},
    "3" => %{y: 76.2, room: 67.3},
    "4" => %{y: 45.3, room: 68.0}
  }

  # The seats in their order. `mounts`: the middle of the seat across (x,
  # inches from the side of the door) at its factory place in a row.
  @seats [
    %{
      key: "bench3",
      name: "3 seats",
      width: 54.0,
      depth: 22.0,
      places: 3,
      mounts: %{"2" => 42.8}
    },
    %{
      key: "bench36",
      name: "2 seats, 36 in",
      width: 36.0,
      depth: 20.5,
      places: 2,
      mounts: %{"2" => 50.7, "3" => 50.7, "4" => 50.7}
    },
    %{
      key: "single",
      name: "1 seat",
      width: 16.0,
      depth: 20.0,
      places: 1,
      mounts: %{"3" => 9.3}
    },
    %{
      key: "bench31d",
      name: "2 seats, 31 in, driver side",
      width: 31.0,
      depth: 20.5,
      places: 2,
      mounts: %{"2" => 50.5, "3" => 50.5, "4" => 50.5}
    },
    %{
      key: "bench31p",
      name: "2 seats, 31 in, door side",
      width: 31.0,
      depth: 20.5,
      places: 2,
      mounts: %{"2" => 19.5, "4" => 19.5}
    }
  ]

  # The layouts: the seats with belts in all (with the two in front), and
  # the row of each seat. A seat that is not in the layout is out.
  @layouts [
    {12,
     %{"bench3" => "2", "bench36" => "3", "single" => "3", "bench31d" => "4", "bench31p" => "4"}},
    {8, %{"bench3" => "2", "bench36" => "3", "single" => "3"}},
    {5, %{"bench3" => "2"}},
    {2, %{}}
  ]

  @doc "The model of van with these seats."
  def model, do: @model

  @doc "True for a van with these seats."
  def passenger?(%{params: %{"model" => @model}}), do: true
  def passenger?(_van), do: false

  @doc "The seats, in their order."
  def seats, do: @seats

  @doc "The rows, from the front: `\"2\"`, `\"3\"` and `\"4\"`."
  def rows, do: ["2", "3", "4"]

  @doc "The layouts: `{seats in all, the row of each seat}`."
  def layouts, do: @layouts

  @doc "The key of the parameter of the van for a seat."
  def param(%{key: key}), do: "seat_" <> key

  # The seats of the planner of the page Van (priv/static/van-planner), and
  # the seats here. "b31l" is on the side of the driver.
  @plan_seats %{
    "b3" => "bench3",
    "b36" => "bench36",
    "cap" => "single",
    "b31l" => "bench31d",
    "b31r" => "bench31p"
  }

  @doc """
  The rows of the seats in a plan of the planner of the page Van, as the
  values of the parameters of the van. A seat with no row is out. A seat
  that the plan does not have, or a row that is not 2, 3 or 4, gives no
  value.
  """
  @spec plan_values(map()) :: %{String.t() => String.t()}
  def plan_values(%{"seats" => seats}) when is_map(seats) do
    for {id, %{"row" => row}} <- seats,
        key = @plan_seats[id],
        key != nil,
        value = plan_row(row),
        value != nil,
        into: %{},
        do: {"seat_" <> key, value}
  end

  def plan_values(_plan), do: %{}

  defp plan_row(row) when row in [2, 3, 4], do: Integer.to_string(row)
  defp plan_row(nil), do: "out"
  defp plan_row(_row), do: nil

  @doc "The parameters of the van for the seats: the row of each seat."
  def params do
    {12, rows} = hd(@layouts)

    for seat <- @seats do
      %{
        key: param(seat),
        label: seat.name,
        unit: nil,
        type:
          {:choice, [{"2", "Row 2"}, {"3", "Row 3"}, {"4", "Row 4"}, {"out", "Out of the van"}]},
        default: rows[seat.key],
        note: nil
      }
    end
  end

  @doc "The values of the parameters of a layout (`layouts/0`)."
  def layout_values(rows) do
    Map.new(@seats, &{param(&1), Map.get(rows, &1.key, "out")})
  end

  @doc "The row of each seat of a van: `\"2\"` to `\"4\"`, or `\"out\"`."
  def rows_of(van), do: Map.new(@seats, &{&1.key, van.params[param(&1)] || "out"})

  @doc """
  The seats of a van in their rows, each with its box on the plan of the
  van (inches): `%{seat, row, x, y, w, d}`. `x` is from the side of the
  door, and `y` from the doors at the back. A seat goes to its factory
  place in its row when it is free. Else it goes to the free place
  nearest to it, and a seat with no factory place goes near the wall of
  the driver. A seat that has no room in its row is not in the list.
  Not a passenger van: no seats.
  """
  def placed(van) do
    if passenger?(van), do: place(rows_of(van)), else: []
  end

  @doc "The seats out of the van, in their order."
  def out(van) do
    rows = rows_of(van)
    in_van = MapSet.new(place(rows), & &1.seat.key)
    Enum.reject(@seats, &MapSet.member?(in_van, &1.key))
  end

  @doc "The seats with belts: the two in front, and the places of the seats in the back."
  def count(van), do: 2 + Enum.sum(for p <- placed(van), do: p.seat.places)

  @doc """
  True when a seat has room in a row, and each seat in the van keeps its
  place in its row.
  """
  def fits?(van, key, row) do
    rows = Map.put(rows_of(van), key, row)
    in_rows = Enum.count(rows, fn {_key, r} -> r != "out" end)
    row == "out" or length(place(rows)) == in_rows
  end

  @doc "The seats with belts of a layout (`layouts/0`) on a van, or `nil`."
  def layout(van) do
    rows = rows_of(van)

    Enum.find_value(@layouts, fn {count, layout} ->
      if Map.new(@seats, &{&1.key, Map.get(layout, &1.key, "out")}) == rows, do: count
    end)
  end

  defp place(rows) do
    for row <- rows(), p <- place_row(rows, row), do: p
  end

  # The seats of a row: first the seats with a factory place in the row,
  # then the others, each in the order of the seats.
  defp place_row(rows, row) do
    %{y: y, room: room} = @rows[row]
    {lo, hi} = {@middle - room / 2, @middle + room / 2}

    {mounted, others} =
      @seats
      |> Enum.filter(&(rows[&1.key] == row))
      |> Enum.split_with(&Map.has_key?(&1.mounts, row))

    Enum.reduce(mounted ++ others, [], fn seat, done ->
      want = Map.get(seat.mounts, row, hi - seat.width / 2)

      case spot(seat.width, want, done, {lo, hi}) do
        nil -> done
        x -> done ++ [%{seat: seat, row: row, x: x, y: y, w: seat.width, d: seat.depth}]
      end
    end)
  end

  # The left edge (x) of a free place for a seat of width w: the place
  # with its middle nearest to `want`, between lo and hi. `nil` when the
  # row has no room.
  defp spot(w, want, done, {lo, hi}) do
    clamp = &(&1 |> max(lo + w / 2) |> min(hi - w / 2))
    others = for p <- done, do: {p.x, p.x + p.w}

    [want | Enum.flat_map(others, fn {l, r} -> [l - w / 2, r + w / 2] end)]
    |> Enum.map(clamp)
    |> Enum.filter(fn x ->
      x - w / 2 >= lo - 0.001 and x + w / 2 <= hi + 0.001 and
        Enum.all?(others, fn {l, r} -> x + w / 2 <= l + 0.001 or x - w / 2 >= r - 0.001 end)
    end)
    |> Enum.min_by(&abs(&1 - want), fn -> nil end)
    |> then(&(&1 && Float.round(&1 - w / 2, 1)))
  end
end
