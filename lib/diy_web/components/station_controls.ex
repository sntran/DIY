defmodule DIYWeb.StationControls do
  @moduledoc """
  The controls of a station of a home hub that are not switches, below its
  switches in the panel of the station:

  - The speed of the AC charge. The hub sets it on the home network
    (`tools/diy-hub/control.go`). A select sends the event `maker_charge`
    with the item and the speed in %. The app of Pecron sets the speed in
    steps of 10 %.
  - The rules of the station, which the hub runs (`tools/diy-hub/rules.go`).
    The events `hub_rule_add`, `hub_rule_toggle` and `hub_rule_delete` go
    to `DIYWeb.MakerLink`.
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

  @doc "The speed of the AC charge and the rules of a station of a hub."
  def controls(assigns) do
    ~H"""
    <.charge station={@station} item={@item} />
    <.rules :if={@station.rules} station={@station} />
    """
  end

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

  attr :station, :map,
    required: true,
    doc: "the station of an item of a hub, with its rules (`DIYWeb.MakerLink.station/2`)"

  @doc """
  The rules of a station: each rule in words, with its state and its keys,
  and the form of a new rule. While the hub has not told the end of the
  last list of rules, the keys wait.
  """
  def rules(assigns) do
    assigns = assign(assigns, rules: assigns.station.rules)

    ~H"""
    <section id="hub-rules" class="flex flex-col gap-2" aria-labelledby="hub-rules-title">
      <h3 id="hub-rules-title" class="font-bold">Rules ({@rules.on} on)</h3>
      <p class="text-sm">
        The home hub runs these rules on the home Wi-Fi, also when no page is open.
        For each part, the first rule that matches sets it. A rule that lowers the
        charge or turns a part off acts at once. A rule that raises the charge or
        turns a part on waits for its time first.
      </p>
      <p :if={not @rules.known} id="hub-rules-wait" class="text-sm">
        The app waits for the rules of the hub.
      </p>
      <p :if={@rules.known and @rules.list == []} id="hub-rules-none" class="text-sm">
        This station has no rules.
      </p>
      <ul :if={@rules.list != []} id="hub-rule-list" class="flex flex-col gap-2">
        <li :for={rule <- @rules.list} id={"hub-rule-#{rule.id}"} class="flex flex-col gap-1">
          <p>{rule.text}</p>
          <p class="text-sm">{rule.state_text}</p>
          <div class="flex gap-2">
            <button
              type="button"
              id={"hub-rule-toggle-#{rule.id}"}
              class="btn btn-sm"
              phx-click="hub_rule_toggle"
              phx-value-id={rule.id}
              disabled={@rules.busy}
            >
              {if rule.on, do: "Turn off", else: "Turn on"}
            </button>
            <button
              type="button"
              id={"hub-rule-delete-#{rule.id}"}
              class="btn btn-sm"
              phx-click="hub_rule_delete"
              phx-value-id={rule.id}
              disabled={@rules.busy}
            >
              Delete
            </button>
          </div>
        </li>
      </ul>
      <form
        :if={@rules.known}
        id="hub-rule-form"
        phx-submit="hub_rule_add"
        class="flex flex-col gap-2"
      >
        <input type="hidden" name="key" value={@station.device} />
        <label for="hub-rule-when">When</label>
        <select id="hub-rule-when" name="when" class="select select-sm">
          <option :for={{value, name, unit} <- MakerLink.rule_numbers()} value={value}>
            {name} ({unit})
          </option>
        </select>
        <label for="hub-rule-min">is at least (empty for no lowest number)</label>
        <input
          id="hub-rule-min"
          name="min"
          type="number"
          min="0"
          step="any"
          class="input input-sm"
        />
        <label for="hub-rule-max">and under (empty for no highest number)</label>
        <input
          id="hub-rule-max"
          name="max"
          type="number"
          min="0"
          step="any"
          class="input input-sm"
        />
        <label for="hub-rule-for">for this many seconds (0 for no wait)</label>
        <input
          id="hub-rule-for"
          name="for"
          type="number"
          min="0"
          max="3600"
          step="1"
          value="0"
          class="input input-sm"
        />
        <label for="hub-rule-then">then</label>
        <select id="hub-rule-then" name="then" class="select select-sm">
          <option :for={{value, text} <- MakerLink.rule_changes()} value={value}>{text}</option>
        </select>
        <button
          type="submit"
          id="hub-rule-add"
          class="btn btn-sm self-start"
          disabled={@rules.busy or @rules.full}
        >
          Add the rule
        </button>
      </form>
      <p :if={@rules.error} id="hub-rule-error" class="text-sm text-error">{@rules.error}</p>
      <p id="hub-rules-status" role="status" class="text-sm">{@rules.status}</p>
    </section>
    """
  end
end
