defmodule DIY.Network do
  @moduledoc """
  The network of the tests: the handler of the setting `:service_worker`
  of the library Web (`config/test.exs`). It gets each request of
  `Web.fetch/2` before the network. A test gives a handler to each host
  that the app calls. A handler takes the `Web.Request` and gives the
  `Web.Response`, or `nil` for the real network. A handler that raises is
  a network that fails.

  A request finds the handler of its own test, also from a process that
  the test started (`client_id` of the event). After `share/0`, the
  handlers of the test answer all the processes.
  """

  use Web

  @table __MODULE__

  @doc "Starts the table of the handlers (test/test_helper.exs)."
  def start, do: :ets.new(@table, [:named_table, :public, read_concurrency: true])

  @doc "Gives a handler to a host, for the calling test."
  def stub(host, handler) when is_function(handler, 1) do
    :ets.insert(@table, {{self(), host}, handler})
    :ok
  end

  @doc "The handlers of the calling test answer all the processes, until it ends."
  def share do
    :ets.insert(@table, {:shared, self()})
    ExUnit.Callbacks.on_exit(fn -> :ets.delete(@table, :shared) end)
    :ok
  end

  @impl Web
  def fetch(request, %{client_id: client}) do
    host = URL.hostname(URL.new(Request.url(request)))
    shared = for {:shared, pid} <- :ets.lookup(@table, :shared), do: pid

    case Enum.flat_map([client | shared], &:ets.lookup(@table, {&1, host})) do
      [{_key, handler} | _shared] -> handler.(request)
      [] -> raise "The test has no handler for the host #{host}."
    end
  end

  @doc "A handler that gives JSON."
  def json(value), do: fn _request -> Response.json(value) end

  @doc "A handler that gives a status and a text."
  def status(status, text \\ ""), do: fn _request -> Response.new(text, status: status) end

  @doc "A handler of a network that fails."
  def down, do: fn _request -> raise TypeError, "fetch failed: the network is down" end

  @doc "The value of a header field of a request."
  def header(request, name), do: Headers.get(request.headers, name)
end
