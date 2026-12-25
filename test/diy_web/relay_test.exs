defmodule DIYWeb.RelayTest do
  @moduledoc "The relay of the app to the cloud of Pecron (`DIYWeb.Relay`)."
  use DIYWeb.ConnCase, async: true

  use Web, only: [Request, Response]

  alias DIY.{Network, Stubs}

  # A request of a page of the app, with a token.
  defp page(conn, token \\ "phk_test") do
    conn
    |> put_req_header("sec-fetch-site", "same-origin")
    |> put_req_header("authorization", "Bearer " <> token)
  end

  # A control of the outlets: JSON, as the page sends it.
  defp command(conn, id, body, token \\ "phk_test") do
    conn
    |> page(token)
    |> put_req_header("content-type", "application/json")
    |> post("/relay/pecron/command/" <> id, JSON.encode!(body))
  end

  test "the stations of the account of the token, with no cache", %{conn: conn} do
    Stubs.pecron(fn request ->
      assert Network.header(request, "authorization") == "Bearer phk_test"

      Response.json(%{
        "devices" => [%{"id" => "dev_1", "state" => %{"battery_percentage" => 50}}]
      })
    end)

    conn = conn |> page() |> get("/relay/pecron/stations")
    assert %{"stations" => [%{"id" => "dev_1", "battery" => 50}]} = json_response(conn, 200)
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    refute get_resp_header(conn, "set-cookie") != []
  end

  test "the errors of the cloud", %{conn: conn} do
    for {answer, status, error} <- [
          {Network.status(401, "no"), 401, "token"},
          {Network.status(500, "no"), 502, "failed"},
          {Network.down(), 502, "unreachable"}
        ] do
      Stubs.pecron(answer)
      conn = conn |> page() |> get("/relay/pecron/stations")
      assert json_response(conn, status) == %{"error" => error}
    end
  end

  test "a control of the outlets of a station", %{conn: conn} do
    Stubs.pecron(fn request ->
      assert Request.url(request) == "https://app.pecron.com/api/ha/command/dev_1"
      Response.json(%{})
    end)

    conn = command(conn, "dev_1", %{"part" => "dc", "on" => true})
    assert json_response(conn, 200) == %{"ok" => true}

    Stubs.pecron(Network.status(401, "no"))

    conn = command(build_conn(), "dev_1", %{"part" => "ac", "on" => false})
    assert json_response(conn, 401) == %{"error" => "token"}
  end

  # The page encodes the id of the station (assets/js/maker_link.js).
  test "a control of a station with the id productKey:deviceKey", %{conn: conn} do
    Stubs.pecron(fn request ->
      assert Request.url(request) == "https://app.pecron.com/api/ha/command/pk1%3Adev_1"
      Response.json(%{})
    end)

    for id <- ["pk1%3Adev_1", "pk1:dev_1"] do
      conn = command(conn, id, %{"part" => "dc", "on" => true})
      assert json_response(conn, 200) == %{"ok" => true}
    end
  end

  test "a whole round with the fake cloud of the walk: the stations, a control, the new state",
       %{conn: conn} do
    Stubs.pecron()
    stations = fn token -> build_conn() |> page(token) |> get("/relay/pecron/stations") end

    assert %{"stations" => [%{"id" => "dev_1", "ac" => "on", "battery" => 82}]} =
             json_response(stations.("phk_walk"), 200)

    conn = command(conn, "dev_1", %{"part" => "ac", "on" => false}, "phk_walk")
    assert json_response(conn, 200) == %{"ok" => true}
    assert %{"stations" => [%{"ac" => "off"}]} = json_response(stations.("phk_walk"), 200)
    assert json_response(stations.("phk_other"), 401) == %{"error" => "token"}
  end

  test "the relay sends no request that is not a request of the app", %{conn: conn} do
    # No call goes to the cloud.
    Stubs.pecron(fn _request -> flunk("a call to the cloud") end)

    # A request of a different site, or with no site.
    for site <- [["cross-site"], ["same-site"], []] do
      conn =
        Enum.reduce(site, conn, &put_req_header(&2, "sec-fetch-site", &1))
        |> put_req_header("authorization", "Bearer phk_test")
        |> get("/relay/pecron/stations")

      assert json_response(conn, 403) == %{"error" => "origin"}
    end

    # No token, a token with a space, and a token that is too long. Also a
    # token that is not a token of the portal of Pecron (no "phk_").
    no_token =
      build_conn()
      |> put_req_header("sec-fetch-site", "same-origin")
      |> get("/relay/pecron/stations")

    assert json_response(no_token, 401) == %{"error" => "token"}

    for token <- ["phk test", "phk_" <> String.duplicate("a", 509), "", "x", "phk_"] do
      conn = build_conn() |> page(token) |> get("/relay/pecron/stations")
      assert json_response(conn, 401) == %{"error" => "token"}
    end

    # A body that is not JSON.
    conn =
      build_conn()
      |> page()
      |> put_req_header("content-type", "application/json")
      |> post("/relay/pecron/command/dev_1", "part=ac&on=true")

    assert json_response(conn, 400) == %{"error" => "request"}

    # A part that is not a switch, a value that is not true or false, and an
    # id that is not an id.
    for {id, body} <- [
          {"dev_1", %{"part" => "battery", "on" => true}},
          {"dev_1", %{"part" => "ac", "on" => "yes"}},
          {"dev_1", %{"part" => "ac"}},
          {"dev_1", ["ac", true]},
          {"dev%2F1", %{"part" => "ac", "on" => true}},
          {"dev%zz", %{"part" => "ac", "on" => true}},
          {"dev%FF", %{"part" => "ac", "on" => true}},
          {"dev_1/", %{"part" => "ac", "on" => true}},
          # A body of more than 8 MB (config/config.exs).
          {"dev_1", %{"part" => "ac", "on" => true, "more" => String.duplicate("a", 8_000_000)}}
        ] do
      conn = command(build_conn(), id, body)
      assert json_response(conn, 400) == %{"error" => "request"}
    end
  end
end
