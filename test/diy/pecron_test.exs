defmodule DIY.PecronTest do
  @moduledoc "The cloud of Pecron, through its API for Home Assistant (`DIY.Pecron`)."
  use ExUnit.Case, async: true
  use ExUnitProperties

  use Web, only: [Request, Response, await: 1]

  alias DIY.{Network, Pecron, Stubs}

  # An answer of /api/ha/devices: an E3800LFP with all its parts, and an
  # F5000LFP that is offline, with switches of 1 and 0.
  @devices %{
    "devices" => [
      %{
        "id" => "dev_1",
        "name" => "Garage battery",
        "model" => "E3800LFP",
        "sn" => "AABBCCDDEEFF",
        "online" => true,
        "state" => %{
          "battery_percentage" => 82,
          "total_input_power" => 640,
          "total_output_power" => 1250.5,
          "ac_switch_hm" => true,
          "dc_switch_hm" => false,
          "battery_voltage" => 53.1
        },
        "entities" => []
      },
      %{
        "id" => "dev-2",
        "name" => "Cabin",
        "model" => "F5000LFP",
        "online" => false,
        "state" => %{"ac_switch_hm" => 1, "dc_switch_hm" => 0}
      }
    ]
  }

  test "the stations of an account: the parts that the app reads" do
    Stubs.pecron(fn request ->
      assert request.method == "GET"
      assert Request.url(request) == "https://app.pecron.com/api/ha/devices"
      assert Network.header(request, "authorization") == "Bearer phk_test"
      Response.json(@devices)
    end)

    assert Pecron.stations("phk_test") ==
             {:ok,
              [
                %{
                  "id" => "dev_1",
                  "name" => "Garage battery",
                  "model" => "E3800LFP",
                  "online" => true,
                  "battery" => 82,
                  "input" => 640,
                  "output" => 1250.5,
                  "ac" => "on",
                  "dc" => "off"
                },
                %{
                  "id" => "dev-2",
                  "name" => "Cabin",
                  "model" => "F5000LFP",
                  "online" => false,
                  "battery" => nil,
                  "input" => nil,
                  "output" => nil,
                  "ac" => "on",
                  "dc" => "off"
                }
              ]}
  end

  test "an answer that the app cannot read, a refused token, and no answer" do
    for {answer, result} <- [
          {Network.json(%{"devices" => "none"}), {:error, :failed}},
          {Network.json(%{"devices" => List.duplicate(%{}, 101)}), {:error, :failed}},
          {Network.status(401, "no"), {:error, :token}},
          {Network.status(403, "no"), {:error, :token}},
          {Network.status(500, "no"), {:error, :failed}},
          {Network.down(), {:error, :unreachable}}
        ] do
      Stubs.pecron(answer)
      assert Pecron.stations("phk_test") == result
    end
  end

  test "a control of the AC or DC outlets of one station" do
    test = self()

    Stubs.pecron(fn request ->
      assert request.method == "POST"
      assert Request.url(request) == "https://app.pecron.com/api/ha/command/dev_1"
      assert Network.header(request, "authorization") == "Bearer phk_test"
      assert Network.header(request, "content-type") == "application/json"
      send(test, {:body, await(Request.json(request))})
      Response.json(%{"ok" => true})
    end)

    assert Pecron.command("phk_test", "dev_1", "ac", false) == :ok
    assert_received {:body, %{"properties" => [%{"code" => "ac_switch_hm", "value" => false}]}}
    assert Pecron.command("phk_test", "dev_1", "dc", true) == :ok
    assert_received {:body, %{"properties" => [%{"code" => "dc_switch_hm", "value" => true}]}}

    Stubs.pecron(Network.status(401, "no"))
    assert Pecron.command("phk_test", "dev_1", "ac", true) == {:error, :token}
    assert Pecron.switches() == ["ac", "dc"]

    # An id of the form productKey:deviceKey goes in one part of the path.
    Stubs.pecron(fn request ->
      send(test, {:url, Request.url(request)})
      Response.json(%{"ok" => true})
    end)

    assert Pecron.command("phk_test", "pk1:dev_1", "ac", true) == :ok
    assert_received {:url, "https://app.pecron.com/api/ha/command/pk1%3Adev_1"}
  end

  test "one call: no new try, no redirect, a body that is not JSON, and one deadline" do
    test = self()

    # An error of the server: one call, with no new try.
    Stubs.pecron(fn _request ->
      send(test, :call)
      Response.new("no", status: 500)
    end)

    assert Pecron.stations("phk_test") == {:error, :failed}
    assert_received :call
    refute_received :call

    # A redirect: the token does not go to a different path
    # (test/diy/fetch_test.exs has the same with a server).
    Stubs.pecron(fn request ->
      assert request.redirect == "manual"
      Response.redirect("https://app.pecron.com/api/other")
    end)

    assert Pecron.stations("phk_test") == {:error, :failed}

    # A body that is not JSON, with the type of JSON.
    Stubs.pecron(fn _request ->
      Response.new("<html>", headers: %{"content-type" => "application/json"})
    end)

    assert Pecron.stations("phk_test") == {:error, :failed}

    # No answer before the deadline of the call.
    Stubs.pecron(fn _request ->
      Process.sleep(5_000)
      Response.json(%{"devices" => []})
    end)

    assert Pecron.stations("phk_test") == {:error, :unreachable}
  end

  test "the ids and the parts that the app takes" do
    assert Pecron.id?("dev_1-A")
    refute Pecron.id?("dev/1")
    refute Pecron.id?("")
    refute Pecron.id?(String.duplicate("a", 65))
    refute Pecron.id?(5)
    # The form productKey:deviceKey of the portal.
    assert Pecron.id?("pk1:dev_1")
    refute Pecron.id?("pk1:")
    refute Pecron.id?("a:b:c")

    [station] =
      Pecron.read_stations(%{
        "devices" => [
          %{
            "id" => "a",
            "name" => String.duplicate("x", 201),
            "model" => 5,
            "online" => "yes",
            "state" => %{
              "battery_percentage" => 101,
              "total_input_power" => -5,
              "total_output_power" => "9",
              "ac_switch_hm" => "on"
            }
          },
          %{"id" => "a"},
          %{"id" => "b/c"},
          %{"name" => "no id"},
          "device"
        ]
      })

    assert station == %{
             "id" => "a",
             "name" => nil,
             "model" => nil,
             "online" => false,
             "battery" => nil,
             "input" => nil,
             "output" => nil,
             "ac" => nil,
             "dc" => nil
           }

    assert Pecron.read_stations(%{"devices" => [%{"id" => "a", "state" => "none"}]})
           |> hd()
           |> Map.get("battery") == nil

    assert Pecron.read_stations("none") == nil
  end

  property "each station of an answer has the parts that the app reads, in their ranges" do
    value =
      one_of([
        constant(nil),
        boolean(),
        integer(-5..110),
        integer(999_990..1_000_010),
        float(min: -5.0, max: 2.0e6),
        string(:ascii)
      ])

    code =
      member_of(
        ~w(battery_percentage total_input_power total_output_power ac_switch_hm dc_switch_hm other)
      )

    check all(
            devices <-
              list_of(
                fixed_map(%{
                  "id" =>
                    one_of([string(:alphanumeric, min_length: 1, max_length: 8), constant("x y")]),
                  "state" => map(list_of(tuple({code, value}), max_length: 8), &Map.new/1)
                }),
                max_length: 6
              )
          ) do
      stations = Pecron.read_stations(%{"devices" => devices})
      assert length(stations) <= length(devices)
      assert stations == Enum.uniq_by(stations, & &1["id"])

      for station <- stations do
        assert Pecron.id?(station["id"])

        assert is_nil(station["battery"]) or station["battery"] in 0..100 or
                 (is_float(station["battery"]) and station["battery"] >= 0 and
                    station["battery"] <= 100)

        for part <- ~w(input output),
            do:
              assert(is_nil(station[part]) or (station[part] >= 0 and station[part] <= 1_000_000))

        for part <- ~w(ac dc), do: assert(station[part] in [nil, "on", "off"])
      end
    end
  end
end
