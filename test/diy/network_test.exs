defmodule DIY.NetworkTest do
  # Not async: the shared handlers answer all the processes.
  use ExUnit.Case, async: false

  alias DIY.{Fetch, Network}

  # A request from a process that the test did not start: it has no
  # `$callers`.
  defp far(url) do
    test = self()

    spawn(fn ->
      send(test, {:answer, try(do: Fetch.json(url, []), rescue: (error -> error))})
    end)

    receive do: ({:answer, answer} -> answer)
  end

  test "a handler answers its own test, and all the processes after share/0" do
    url = "https://one.example/"
    Network.stub("one.example", Network.json(1))
    assert Fetch.json(url, []) == {:ok, 200, 1}
    assert %RuntimeError{message: "The test has no handler" <> _} = far(url)
    Network.share()
    assert far(url) == {:ok, 200, 1}
  end
end
