defmodule DIY.Network do
  @moduledoc """
  The network of the tests: `fetch/2` takes the place of `Web.fetch/2`
  (`DIY.Fetch`). A test gives a handler to each host that the app calls.
  A handler is the same as the handler `fetch` of a server: it takes the
  `Web.Request` and gives the `Web.Response`. A handler that raises is a
  network that fails.

  A request finds the handler of its own test, also from a process that
  the test started (`$callers`, as `Task` and LiveView set it). After
  `share/0`, the handlers of the test answer all the processes.
  """

  use Web, only: [AbortSignal, EventTarget, Headers, Promise, Request, Response, TypeError, URL]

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

  @doc "`Web.fetch/2` with the handler of the host. It stops at the signal of the request."
  def fetch(input, init) do
    request = Request.new(input, init)
    handler = handler(URL.hostname(URL.new(Request.url(request))))

    if AbortSignal.aborted?(request.signal),
      do: Promise.reject(AbortSignal.reason(request.signal)),
      else: Promise.race([answer(handler, request), aborted(request.signal)])
  end

  # The handler runs in its own process: it can wait.
  defp answer(handler, request), do: request |> Promise.resolve() |> Promise.then(handler)

  # A promise that rejects at the abort of the signal.
  defp aborted(signal) do
    {aborted, _resolve, reject} = Promise.with_resolvers()

    EventTarget.add_event_listener(signal, "abort", fn _event ->
      reject.(AbortSignal.reason(signal))
    end)

    aborted
  end

  defp handler(host) do
    shared = for {:shared, pid} <- :ets.lookup(@table, :shared), do: pid

    Enum.find_value([self() | Process.get(:"$callers", [])] ++ shared, fn pid ->
      case :ets.lookup(@table, {pid, host}) do
        [{_key, handler}] -> handler
        [] -> nil
      end
    end) || raise "The test has no handler for the host #{host}."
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
