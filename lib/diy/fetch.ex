defmodule DIY.Fetch do
  @moduledoc """
  The requests of the app to other services, with the Fetch API of the
  library Web (`Web.fetch/2`), as in a browser.

  - `get/3` reads the JSON of a public service: the weather, the sky and
    the plans. It tries again after an error that can go away.
  - `json/2` makes one request, with the options of the Fetch API.

  On Cloudflare, the VM sends its HTTP through `fetch()` of the Worker.

  The configuration, for the tests:

  - `:fetch`: a function with the arguments of `Web.fetch/2`.
  - `:waits`: the times in milliseconds before each new try of `get/3`.
  - `:limit`: the time limit in milliseconds of all the tries of `get/3`.
  """

  use Web,
    only: [AbortSignal, Promise, Response, TypeError, URL, URLSearchParams, await: 1]

  # The time limit of all the tries of get/3, and the times before each new
  # try, in milliseconds.
  @limit 20_000
  @waits [1_000, 2_000, 4_000]

  # The answers of a service that can change on a new try.
  @busy [408, 429, 500, 502, 503, 504]

  @doc """
  Gets the JSON of a public service, at a URL with the parameters
  `params`. `name` starts the text of an error. A service that is busy or
  that does not answer gets a new try, in the time limit of all the tries.
  """
  @spec get(String.t(), keyword(), String.t()) :: {:ok, term()} | {:error, String.t()}
  def get(url, params, name) do
    query = params |> URLSearchParams.new() |> URLSearchParams.to_string()
    url = url |> URL.new() |> URL.search(query)

    init = [signal: AbortSignal.timeout(config()[:limit] || @limit)]

    case try_get(url, init, config()[:waits] || @waits) do
      {:ok, 200, body} -> {:ok, body}
      {:ok, status, _body} -> {:error, "#{name} answered #{status}."}
      {:error, error} -> {:error, "#{name} did not answer (#{Exception.message(error)})."}
    end
  end

  defp try_get(url, init, []), do: json(url, init)

  defp try_get(url, init, [wait | waits]) do
    answer = json(url, init)

    if again?(answer) do
      Process.sleep(wait)
      try_get(url, init, waits)
    else
      answer
    end
  end

  # An error of the network is a TypeError. The end of the time limit is a
  # DOMException: it gets no new try. An answer that is too large (the
  # setting `:max_body_size` of Web) is too large the next time too.
  defp again?({:ok, status, _body}), do: status in @busy
  defp again?({:error, %TypeError{cause: {:max_body_size, _size}}}), do: false
  defp again?({:error, error}), do: is_struct(error, TypeError)

  @doc """
  Makes one request, and reads all its answer. The result is the status
  and the body, or the error of the network or of the signal. The body is
  the value of its JSON, or its text when it is not JSON.
  """
  @spec json(URL.t() | String.t(), keyword()) ::
          {:ok, non_neg_integer(), term()} | {:error, Exception.t()}
  def json(url, init) do
    fetch = config()[:fetch] || (&Web.fetch/2)

    fetch.(url, init)
    |> Promise.then(fn response ->
      Promise.then(Response.text(response), &{:ok, response.status, read(&1)})
    end)
    |> Promise.catch(&{:error, &1})
    |> await()
  end

  defp read(text) do
    case JSON.decode(text) do
      {:ok, value} -> value
      {:error, _reason} -> text
    end
  end

  defp config, do: Application.get_env(:diy, __MODULE__, [])
end
