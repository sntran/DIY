defmodule DIY.FetchTest do
  # Not async: a test changes the times before each new try.
  use ExUnit.Case, async: false
  use ExUnitProperties
  use Web, only: [AbortSignal, DOMException, Request, Response, URL, URLSearchParams, await: 1]

  alias DIY.{Fetch, Network}

  @url "https://service.example/data"
  @host "service.example"

  # A real server, with a handler. The requests to it go to the network.
  defp server(handler) do
    handler = fn request, _event -> handler.(request) end

    options = [plug: {Web, handler}, ip: :loopback, port: 0, startup_log: false]
    server = start_supervised!({Bandit, options}, id: :server)

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    Network.stub("127.0.0.1", fn _request -> nil end)
    "http://127.0.0.1:#{port}"
  end

  defp path(request), do: request |> Request.url() |> URL.new() |> URL.pathname()

  describe "with a server" do
    test "the JSON, the text of a body that is not JSON, and a redirect" do
      test = self()

      url =
        server(fn request ->
          send(test, {path(request), Network.header(request, "authorization")})

          case path(request) do
            "/json" -> Response.json(%{"a" => [1, 2.5, "ñ"]})
            "/html" -> Response.new("<html>", status: 502)
            "/away" -> Response.redirect("http://127.0.0.1/other")
          end
        end)

      assert Fetch.json(url <> "/json", []) == {:ok, 200, %{"a" => [1, 2.5, "ñ"]}}
      assert Fetch.json(url <> "/html", []) == {:ok, 502, "<html>"}

      # The token goes to no other URL.
      headers = %{"authorization" => "Bearer secret"}

      assert {:ok, 302, _body} =
               Fetch.json(url <> "/away", headers: headers, redirect: "manual")

      assert_received {"/away", "Bearer secret"}
      refute_received {"/other", _token}
    end

    test "a post of JSON" do
      url = server(fn request -> Response.json(%{"got" => await(Request.json(request))}) end)
      init = [method: "POST", body: JSON.encode!(%{"on" => true})]
      assert Fetch.json(url, init) == {:ok, 200, %{"got" => %{"on" => true}}}
    end

    test "no server, and an answer after the time limit" do
      url =
        server(fn _request ->
          Process.sleep(500)
          Response.new("late")
        end)

      assert {:error, %DOMException{name: "TimeoutError"}} =
               Fetch.json(url, signal: AbortSignal.timeout(100))

      stop_supervised!(:server)
      assert {:error, %Web.TypeError{}} = Fetch.json(url, [])

      assert {:error, "The test did not answer (fetch failed" <> _} =
               Fetch.get(url, [], "The test")
    end
  end

  describe "get/3" do
    # Each request gets the next answer of a list.
    defp answers(answers) do
      agent = start_supervised!({Agent, fn -> answers end})

      Network.stub(@host, fn request ->
        Agent.get_and_update(agent, fn [answer | rest] -> {answer, rest} end).(request)
      end)

      fn -> agent |> Agent.get(& &1) |> length() end
    end

    defp waits(waits, options \\ []) do
      before = Application.get_env(:diy, Fetch)
      options = [waits: waits] ++ options
      Application.put_env(:diy, Fetch, Keyword.merge(before, options))
      on_exit(fn -> Application.put_env(:diy, Fetch, before) end)
    end

    test "a service that is busy or that does not answer gets a new try" do
      waits([1, 1])
      left = answers([Network.status(503), Network.down(), Network.json(1), Network.json(2)])
      assert Fetch.get(@url, [], "The test") == {:ok, 1}
      assert left.() == 1
    end

    test "the last error is the error of the service" do
      waits([1])
      left = answers([Network.down(), Network.status(503), Network.json(1)])
      assert Fetch.get(@url, [], "The test") == {:error, "The test answered 503."}
      assert left.() == 1
    end

    test "an answer that does not change gets no new try" do
      waits([1])
      left = answers([Network.status(404), Network.json(1)])
      assert Fetch.get(@url, [], "The test") == {:error, "The test answered 404."}
      assert left.() == 1
    end

    # A wrong new try waits for 60 seconds, so the test stops at its limit.
    @tag timeout: 5_000
    test "the end of the time limit gets no new try" do
      waits([60_000], limit: 50)
      late = fn _request -> Process.sleep(5_000) end
      left = answers([late, Network.json(1)])
      assert {:error, "The test did not answer (" <> _} = Fetch.get(@url, [], "The test")
      assert left.() == 1
    end

    test "one time limit is for all the tries" do
      waits([80, 80, 80, 80, 80], limit: 200)
      left = answers(List.duplicate(Network.status(503), 6))

      assert {:error, "The test did not answer (signal timed out)."} =
               Fetch.get(@url, [], "The test")

      # The last tries did not start.
      assert left.() >= 2
    end

    test "an answer that is too large gets no new try" do
      waits([1])
      large = Network.json(String.duplicate("a", 9_000_000))
      left = answers([large, Network.json(1)])
      assert {:error, "The test did not answer (" <> _} = Fetch.get(@url, [], "The test")
      assert left.() == 1
    end

    property "the service gets the parameters" do
      value = one_of([string(:printable), integer(), float(), constant("a+b&c=d %41")])

      check all(params <- list_of({member_of([:a, :b, :zip_code]), value}, max_length: 5)) do
        Network.stub(@host, fn request ->
          url = URL.new(Request.url(request))
          assert request.method == "GET"
          Response.json(url |> URL.search_params() |> Enum.map(&Tuple.to_list/1))
        end)

        expected = for {name, value} <- params, do: [to_string(name), to_string(value)]
        assert Fetch.get(@url, params, "The test") == {:ok, expected}
      end
    end
  end
end
