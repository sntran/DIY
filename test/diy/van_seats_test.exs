defmodule DIY.VanSeatsTest do
  use ExUnit.Case, async: true

  alias DIY.VanSeats

  # A passenger van with the seats of a layout, and changes of rows.
  defp van(changes \\ %{}, model \\ "transit_148_passenger") do
    {:ok, params} = DIY.Catalog.params("camper_van", %{"model" => model})
    %{id: "v", type: "camper_van", params: Map.merge(params, changes)}
  end

  defp seat_param(key), do: "seat_" <> key

  test "a new passenger van has its 12 seats at their factory places" do
    van = van()
    assert VanSeats.passenger?(van)
    assert VanSeats.count(van) == 12
    assert VanSeats.layout(van) == 12
    assert VanSeats.out(van) == []

    places = Map.new(VanSeats.placed(van), &{&1.seat.key, &1})

    # The 3-seat bench is against the wall of the driver in row 2, and it
    # leaves an aisle of near 15.6 in at the door.
    assert %{row: "2", x: 15.8, w: 54.0, y: 107.1} = places["bench3"]
    # The aisle of row 3 is between the 36 in bench and the single seat.
    assert %{row: "3", x: 32.7} = places["bench36"]
    assert %{row: "3", x: 1.4} = places["single"]
    # The two 31 in benches touch in the middle of row 4.
    assert %{row: "4", x: 35.0} = places["bench31d"]
    assert %{row: "4", x: 4.0} = places["bench31p"]
  end

  test "the layouts, and a seat out of the van" do
    for {count, rows} <- VanSeats.layouts() do
      van = van(VanSeats.layout_values(rows))
      assert VanSeats.count(van) == count
      assert VanSeats.layout(van) == count
    end

    van = van(%{seat_param("bench31p") => "out"})
    assert VanSeats.count(van) == 10
    assert VanSeats.layout(van) == nil
    assert [%{key: "bench31p"}] = VanSeats.out(van)
  end

  test "a seat goes to the free place nearest to its factory place" do
    # The 36 in bench in row 4 with the 31 in bench of the driver side: the
    # 36 in bench takes its factory place, and the other goes next to it.
    van =
      van(%{
        seat_param("bench36") => "4",
        seat_param("bench31p") => "out",
        seat_param("single") => "out"
      })

    places = Map.new(VanSeats.placed(van), &{&1.seat.key, &1})
    assert places["bench36"].x == 32.7
    assert places["bench31d"].x == 1.7

    # The single seat has no factory place in row 4: it goes near the wall
    # of the driver, in the free place.
    van = van(%{seat_param("single") => "4", seat_param("bench31p") => "out"})
    places = Map.new(VanSeats.placed(van), &{&1.seat.key, &1})
    assert places["single"].x == 19.0
  end

  test "a row with no room does not take a seat" do
    van = van()
    # Row 2 has the 3-seat bench: a 31 in bench does not fit next to it.
    refute VanSeats.fits?(van, "bench31d", "2")
    # Row 4 has the two 31 in benches: the 36 in bench takes the place of
    # one of them only when that one goes out.
    refute VanSeats.fits?(van, "bench36", "4")
    assert VanSeats.fits?(van(%{seat_param("bench31p") => "out"}), "bench36", "4")
    assert VanSeats.fits?(van, "bench3", "out")

    # A stored build with too many seats in a row: the seat with no room is
    # out of the van.
    van = van(%{seat_param("bench36") => "4"})
    assert "bench31p" in Enum.map(VanSeats.out(van), & &1.key)
  end

  test "each seat is a parameter of the van: its row, or out" do
    params = VanSeats.params()
    kind = DIY.Catalog.kind("camper_van")
    assert Enum.all?(params, &(&1 in kind.params))
    assert length(params) == length(VanSeats.seats())

    assert %{default: "2", type: {:choice, choices}} =
             Enum.find(params, &(&1.key == "seat_bench3"))

    assert {"out", "Out of the van"} in choices
  end

  test "the rows of the seats in a plan of the planner" do
    plan = %{
      "seats" => %{
        "b3" => %{"row" => 3},
        "b36" => %{"row" => nil},
        "cap" => %{"row" => 2},
        "b31l" => %{"row" => 4},
        "b31r" => %{"row" => 9},
        "sofa" => %{"row" => 2},
        "b99" => "text"
      }
    }

    assert VanSeats.plan_values(plan) == %{
             "seat_bench3" => "3",
             "seat_bench36" => "out",
             "seat_single" => "2",
             "seat_bench31d" => "4"
           }

    assert VanSeats.plan_values(%{"seats" => "text"}) == %{}
    assert VanSeats.plan_values(%{}) == %{}
  end

  test "a van of a different model has no seats in the back" do
    van = van(%{}, "transit_148")
    refute VanSeats.passenger?(van)
    assert VanSeats.placed(van) == []
    assert VanSeats.count(van) == 2
    refute VanSeats.passenger?(%{params: %{}})
    assert VanSeats.model() == "transit_148_passenger"
  end
end
