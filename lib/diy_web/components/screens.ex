defmodule DIYWeb.Screens do
  @moduledoc """
  The screens that work on the stage of an item (`DIYWeb.Stage`, the slot
  `screen`). My rule (December 2026): a model that has a screen gets a
  screen that the person can tap, and each model says what its screen
  does. `DIYWeb.Stage` knows where the screen of a model is (its region).
  This module says which models have a screen that works, and what it
  shows:

  - `:station`: a power station with the look of the F5000LFP has its
    touch screen (`DIYWeb.StationScreen`), with the numbers of a home hub.
    The screen is small on the front of the model, and a tap brings it
    near (`zoom`). A station that Home Assistant reads keeps its panel.
  - `:home_assistant`: a Home Assistant hub has its LED screen on its top
    (`DIYWeb.HomeAssistant.screen/1`): the address of Home Assistant and
    the key Connect.

  A model with no screen that works shows no screen. A hub with no screen
  of its own, as the router of a DIY home hub, has its setup in its panel
  (`DIYWeb.Inside`). A new screen is a new clause of `of/2` and of
  `screen/1`.
  """
  use DIYWeb, :html

  alias DIYWeb.{HomeAssistant, StationScreen}
  alias DIYWeb.Icon.Shapes

  @doc """
  The screen of an item that works, or `nil`: what it shows (`kind`), and
  if a tap brings it near (`zoom`). `station` is the station of Home
  Assistant of the item, and `unit` its station of the cloud of a maker.
  """
  def of(%{type: "home_assistant"}, _links), do: %{kind: :home_assistant, zoom: false}

  def of(%{type: "power_station"} = item, %{station: nil, unit: unit})
      when unit in [nil, false] or (unit.maker == "hub" and unit.found) do
    if Shapes.look(item) == "power_station", do: %{kind: :station, zoom: true}
  end

  def of(_item, _links), do: nil

  attr :screen, :map, required: true, doc: "the screen of the item (`of/2`)"
  attr :ha, :map, default: nil, doc: "the link to Home Assistant, for its hub"
  attr :station, :map, default: nil, doc: "the station of a home hub, for a power station"
  attr :choices, :list, default: [], doc: "the stations of the home hub that it can link to"
  attr :item, :string, required: true, doc: "the id of the item"
  attr :kwh, :any, default: nil, doc: "the energy of the battery of a station, in kWh"

  @doc "The screen of an item, as its model says."
  def screen(%{screen: %{kind: :home_assistant}} = assigns) do
    ~H"""
    <HomeAssistant.screen ha={@ha} />
    """
  end

  def screen(%{screen: %{kind: :station}} = assigns) do
    ~H"""
    <StationScreen.screen station={@station} choices={@choices} item={@item} kwh={@kwh} />
    """
  end
end
