defmodule DIY.NetworkTest do
  # Not async: the shared handlers answer all the processes.
  use ExUnit.Case, async: false

  alias DIY.{Fetch, Network}

  # A request from a process that the test did not start.
  defp far(url) do
    test = self()

    spawn(fn ->
      send(test, {:answer, Fetch.json(url, [])})
    end)

    receive do: ({:answer, answer} -> answer)
  end

  test "a handler answers its own test, and all the processes after share/0" do
    url = "https://one.example/"
    Network.stub("one.example", Network.json(1))
    assert Fetch.json(url, []) == {:ok, 200, 1}
    assert {:error, %Web.TypeError{cause: {:service_worker, error}}} = far(url)
    assert Exception.message(error) == "The test has no handler for the host one.example."
    Network.share()
    assert far(url) == {:ok, 200, 1}
  end
end
