defmodule DIYWeb.Pictures do
  @moduledoc """
  The pictures of the previews of the links, as a handler `fetch` of the
  library Web:

  - `/s/DATA/picture.png`: a shared house (`DIYWeb.Picture`), in the
    language of the link. `DATA` can also be the id of a short link
    (`DIY.Links`);
  - `/p/DATA/picture.png`: the chart of a link of plans, with the price
    for each kWh (`DIYWeb.PlanChart`).

  The server keeps no copy of the house or the plans of a long link
  (docs/design.md, "The link").
  """
  use Web, only: [Request, Response, URLPattern]

  alias DIY.{Links, PlanLink, Share}
  alias DIYWeb.{Picture, PlanChart}

  @path URLPattern.new(%{pathname: "/:kind(s|p)/:data/picture.png"})

  # The picture of a long link never changes. A short link ends, so its
  # picture stays in a cache for one day only.
  @forever "public, max-age=31536000, immutable"
  @day "public, max-age=86400"

  @impl Web
  def fetch(request, _event) do
    # The router accepts some paths that the pattern refuses, for example
    # with a "/" at the end: they have no picture.
    with %{pathname: %{groups: %{"kind" => kind, "data" => data}}} <-
           URLPattern.exec(@path, Request.url(request)),
         data = URI.decode(data),
         {:ok, png} <- png(kind, data) do
      cache = if Links.id?(data), do: @day, else: @forever
      Response.new(png, headers: %{"content-type" => "image/png", "cache-control" => cache})
    else
      _none -> Response.new(nil, status: 404)
    end
  end

  defp png("s", data) do
    with {:ok, build, summary} <- Share.resolve(data) do
      Gettext.with_locale(DIY.Gettext, summary.locale, fn -> Picture.png(build, summary) end)
    end
  end

  defp png("p", data) do
    with {:ok, plans} <- PlanLink.decode(data), do: PlanChart.png(plans)
  end
end
