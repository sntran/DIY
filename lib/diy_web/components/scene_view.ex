defmodule DIYWeb.SceneView do
  @moduledoc """
  The scene of a house or of a van on a page (`DIYWeb.HouseScene`,
  `DIYWeb.VanScene`), drawn by the browser (the hook Scene,
  `assets/js/scene.js`): from above to place the items, and in 3D to look.
  The buttons of the levels show a level and the levels under it. The
  button Names shows the names of the rooms and of the items from above.
  From above, the scene shows the state of each device of Home Assistant
  (on, off, or unavailable) on its item.

  A scene with `readonly` only shows: a drag moves nothing, and a tap on
  a room or an item tells its name (the page of a shared house).
  """

  use Phoenix.Component

  attr :id, :string, required: true
  attr :facts, :map, required: true, doc: "the facts of the scene"
  attr :item, :string, default: nil, doc: "the chosen item"
  attr :room, :string, default: nil, doc: "the chosen room: a drag on it moves it"
  attr :states, :map, default: %{}, doc: "the states of the devices of Home Assistant, by item"
  attr :class, :string, default: "h-[min(75dvh,640px)]", doc: "the height of the picture"
  attr :readonly, :boolean, default: false, doc: "true for a scene that changes nothing"

  def scene(assigns) do
    assigns =
      assign(
        assigns,
        :toggle,
        "btn btn-sm join-item aria-pressed:bg-base-content aria-pressed:text-base-100"
      )

    ~H"""
    <div
      id={@id}
      phx-hook="Scene"
      phx-update="ignore"
      data-scene={Jason.encode!(@facts)}
      data-item={@item}
      data-room={@room}
      data-states={Jason.encode!(@states)}
      data-readonly={@readonly}
      class="space-y-2"
    >
      <div class="flex flex-wrap items-center justify-between gap-2">
        <div class="flex items-center gap-2">
          <div class="join" role="group" aria-label="The view">
            <button type="button" data-view="top" aria-pressed="true" class={@toggle}>
              From above
            </button>
            <button type="button" data-view="3d" aria-pressed="false" class={@toggle}>3D</button>
          </div>
          <button
            type="button"
            data-names
            aria-pressed="false"
            class="btn btn-sm btn-ghost aria-pressed:bg-base-300"
          >
            Names
          </button>
        </div>
        <div class="join overflow-x-auto" role="group" aria-label="The level">
          <button
            :for={level <- @facts.levels}
            type="button"
            data-level={level.id}
            aria-pressed={to_string(level.id == @facts.level)}
            class={[@toggle, "shrink-0"]}
          >
            {level.name}
          </button>
        </div>
      </div>
      <div
        data-canvas
        class={["relative overflow-hidden rounded-box border border-base-300 bg-base-200", @class]}
      >
        <p data-status class="absolute inset-x-0 top-2 text-center text-sm opacity-70"></p>
      </div>
      <%!-- Only the hook Scene writes the name of the tapped room or item. --%>
      <p :if={@readonly} data-picked role="status" class="text-sm min-h-5"></p>
    </div>
    """
  end
end
