defmodule DIY.PackTest do
  @moduledoc """
  The `DATA` of a link (`DIY.Pack`), against `:zlib` of Erlang. A house in
  the account of a person has the `DATA` that the app made with `:zlib`:
  the same JSON must give the same `DATA`.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias DIY.{Build, House, Pack}

  @max 32 * 1024

  defp zlib(json) do
    z = :zlib.open()
    :ok = :zlib.deflateInit(z, 9, :deflated, -15, 9, :default)
    out = z |> :zlib.deflate(json, :finish) |> IO.iodata_to_binary()
    :zlib.close(z)
    Base.url_encode64(out, padding: false)
  end

  property "a text comes back, and its DATA is the DATA of :zlib" do
    word =
      one_of([
        member_of(["{", ~s("id":), ~s("type":), ~s("bed"), "12.5", "true", "],"]),
        string(:printable)
      ])

    check all(words <- list_of(word, max_length: 400)) do
      json = Enum.join(words)
      data = Pack.encode(json)
      assert data == zlib(json)
      assert Pack.decode(data, max(byte_size(json), 1)) == {:ok, json}
      if json != "", do: assert(Pack.decode(data, byte_size(json) - 1) == {:error, :too_large})
    end
  end

  property "the DATA of a house is the DATA of :zlib" do
    check all(
            size <- integer(600..5000),
            year <- integer(1900..2026),
            floors <- integer(1..3),
            heat <- member_of(~w(gas heat_pump)),
            max_runs: 25
          ) do
      {house, rooms, items} =
        House.preset(%{size: size, year: year, floors: floors, heat: heat, lot: nil})

      json = Build.new() |> Build.put_house(house, rooms, items) |> Build.to_json()
      assert Pack.encode(json) == zlib(json)
    end
  end

  property "each text gives a JSON text or an error" do
    check all(data <- one_of([string(:ascii), string([?A..?Z, ?a..?z, ?0..?9, ?-, ?_])])) do
      case Pack.decode(data, @max) do
        {:ok, text} -> assert byte_size(text) <= @max
        {:error, reason} -> assert reason in [:base64, :inflate, :too_large]
      end
    end
  end

  test "a small DATA with a large text stops at the limit" do
    data = Pack.encode(String.duplicate(" ", 20_000_000))
    assert byte_size(data) < 30_000
    assert Pack.decode(data, @max) == {:error, :too_large}
  end
end
