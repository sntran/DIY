defmodule DIYWeb.Relay do
  @moduledoc """
  The relay of the app to the cloud of the maker of a power station, for a
  person with no Home Assistant (`DIY.Pecron`). A page of the app cannot
  call the cloud of Pecron: its answers have no CORS headers. So the hook
  of the page (`assets/js/maker_link.js`) calls the relay, and the relay
  calls the cloud. The TLA+ model `specs/MakerLink.tla` checks the rules of
  the hook.

  The relay is a handler `fetch` of the library Web, as a Worker has: it
  takes a `Web.Request` and gives a `Web.Response`.

  The rules of the relay:

  - It takes a request of a page of the app only (`sec-fetch-site:
    same-origin`). A page of a different site cannot use it.
  - The token of the person comes in each request (`authorization:
    Bearer phk_…`): a token of the portal of Pecron only. The relay keeps
    no token and writes no token to a log.
    This is a decision of the owner (October 2026): the server sees the
    token for each call, and keeps it for no call.
  - It sends to the cloud only two requests of the app. These are the list
    of the stations, and a control of the AC or DC outlets of one station.
    It follows no redirect.
  - It gives back only the parts that the app reads, and no answer goes to
    a cache (`cache-control: no-store`).
  """
  use Web, only: [Headers, Promise, Request, Response, URLPattern, await: 1]

  alias DIY.Pecron

  # The longest token that the relay takes.
  @max_token 512

  # The path of a control, with the id of the station.
  @command URLPattern.new(%{pathname: "/relay/pecron/command/:id"})

  @impl Web
  def fetch(request, _event) do
    with {:ok, token} <- token(request.headers),
         {:ok, body} <- route(request, token) do
      answer(200, body)
    else
      {:error, :origin} -> answer(403, %{"error" => "origin"})
      {:error, :token} -> answer(401, %{"error" => "token"})
      {:error, :request} -> answer(400, %{"error" => "request"})
      {:error, reason} -> answer(502, %{"error" => Atom.to_string(reason)})
    end
  end

  defp route(%{method: "GET"}, token) do
    with {:ok, stations} <- Pecron.stations(token), do: {:ok, %{"stations" => stations}}
  end

  defp route(%{method: "POST"} = request, token) do
    with {:ok, %{"part" => part, "on" => on}} when is_boolean(on) <- json(request),
         true <- part in Pecron.switches(),
         {:ok, id} <- id(request) do
      with :ok <- Pecron.command(token, id, part, on), do: {:ok, %{"ok" => true}}
    else
      _bad -> {:error, :request}
    end
  end

  # The id of the station in the path. The page encodes it: the id
  # "pk1:dev_1" comes as "pk1%3Adev_1". The router accepts some paths that
  # the pattern refuses, for example with a "/" at the end.
  defp id(request) do
    with %{pathname: %{groups: %{"id" => id}}} <-
           URLPattern.exec(@command, Request.url(request)),
         id = URI.decode(id),
         true <- Pecron.id?(id),
         do: {:ok, id}
  end

  defp json(request),
    do: request |> Request.json() |> Promise.then(&{:ok, &1}, fn _error -> :error end) |> await()

  # The token of a request of a page of the app: a token of the portal of
  # Pecron, printable, with no space.
  defp token(headers) do
    with {:site, "same-origin"} <- {:site, Headers.get(headers, "sec-fetch-site")},
         "Bearer " <> token <- Headers.get(headers, "authorization"),
         true <- byte_size(token) <= @max_token and token =~ ~r/\Aphk_[\x21-\x7e]+\z/ do
      {:ok, token}
    else
      {:site, _site} -> {:error, :origin}
      _no_token -> {:error, :token}
    end
  end

  defp answer(status, body),
    do: Response.json(body, status: status, headers: %{"cache-control" => "no-store"})
end
