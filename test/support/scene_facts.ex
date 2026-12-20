defmodule DIYWeb.SceneFacts do
  @moduledoc """
  The facts of a scene on a page (`DIYWeb.SceneView`), for the tests: the
  attribute data-scene of the scene, as JSON.
  """
  import Phoenix.LiveViewTest

  @doc "The facts of the scene with the selector (the house by default)."
  def facts(view, selector \\ "#house-scene") do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.attribute("data-scene")
    |> hd()
    |> Jason.decode!()
  end

  @doc "The states of the devices of Home Assistant on the scene, by item."
  def states(view, selector \\ "#house-scene") do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.attribute("data-states")
    |> hd()
    |> Jason.decode!()
  end

  @doc "The item of the scene with an id, or nil."
  def item(facts, id), do: Enum.find(facts["items"], &(&1["id"] == id))

  @doc "The ghosts of the devices of Home Assistant on the scene of the house."
  def ghosts(view), do: Enum.filter(facts(view)["items"], & &1["ghost"])

  @doc "The ghost of a device on the scene of the house, or nil."
  def ghost(view, device), do: Enum.find(ghosts(view), &(&1["ghost"] == device))

  @doc "The room of the scene with an id, or nil."
  def room(facts, id), do: Enum.find(facts["rooms"], &(&1["id"] == id))
end
