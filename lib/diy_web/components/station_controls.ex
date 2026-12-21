defmodule DIYWeb.StationControls do
  @moduledoc """
  The controls of a station of a home hub that are not switches: the speed
  of the AC charge. The hub sets it on the home network
  (`tools/diy-hub/control.go`). The panel of a station shows it below its
  switches. A select sends the event `maker_charge` with the item and the
  speed in %. The app of Pecron sets the speed in steps of 10 %.
  """
  use DIYWeb, :html

  alias DIYWeb.MakerLink

  @speeds Enum.to_list(0..100//10)

  @doc "The speeds of the AC charge, in %."
  def speeds, do: @speeds

  attr :station, :map,
    required: true,
    doc: "the station of an item (`DIYWeb.MakerLink.station/2`)"

  attr :item, :string, required: true, doc: "the id of the item"

  @doc """
  The row of the speed of the AC charge, or nothing: the station does not
  tell its speed. While a change waits, or with no link, the select does
  not change.
  """
  def charge(%{station: %{charge: %{} = charge}} = assigns) do
    assigns = assign(assigns, charge: charge, shown: charge.pending || speed(charge.value))

    ~H"""
    <form id="hub-charge-form" phx-change="maker_charge" class="flex flex-col gap-1">
      <input type="hidden" name="item" value={@item} />
      <div class="stage-switch-row stage-row-plain">
        <label for="hub-charge">AC charge speed</label>
        <select
          id="hub-charge"
          name="value"
          class="select select-sm w-24"
          aria-describedby="hub-charge-state"
          disabled={@charge.pending != nil or not @charge.link}
        >
          <option :for={speed <- speeds()} value={speed} selected={speed == @shown}>
            {speed}%
          </option>
        </select>
      </div>
      <p id="hub-charge-state" role="status" class="text-sm">{charge_text(@charge)}</p>
    </form>
    """
  end

  def charge(assigns), do: ~H""

  # The step of 10 % next to a speed that the station tells.
  defp speed(value), do: round(value / 10) * 10

  @doc "The state of the speed of the AC charge, in words."
  def charge_text(%{pending: value}) when is_integer(value),
    do: "The home hub sets it to #{value}%."

  def charge_text(%{link: false}), do: "The home hub cannot reach the station now."

  def charge_text(%{error: error, value: value}) do
    now = "It is #{round(value)}%."
    if error, do: "#{MakerLink.message(error, "hub")} #{now}", else: now
  end
end
