defmodule DIYWeb.StationControls do
  @moduledoc """
  The screens of a station of a home hub that change it, as the screens of
  an F5000LFP (its user manual, F5000 LFP-EN-V1.4): Input and Output
  Settings (`io/1`) and Automation (`automation/1`). Each fills the screen
  that holds it (about 300 by 206 px, dark). The markup only: the logic and
  the data are in `DIYWeb.MakerLink` (`station/2` and the events
  `hub_io` and `maker_charge`) and `DIYWeb.HubRules` (the events
  `hub_rule_*`).

  The hub changes only the parts that DIY knows: the AC charging speed,
  the AC and DC outputs, and the rules. The other rows of the screen show
  the setting with no value: they change on the station.

  A change of the station asks first in the browser (`data-confirm`). The
  key Back of a screen runs `back` (a `Phoenix.LiveView.JS`), or the screen
  has no key Back.
  """
  use DIYWeb, :html

  alias DIYWeb.HubRules

  @speeds Enum.to_list(0..100//10)

  # The rows of Input and Output Settings, by page. Only "charge" changes
  # from DIY.
  @io_rows %{
    1 => [
      {nil, "DC output voltage and power"},
      {"charge", "AC Charging Speed"},
      {nil, "XT60 charging port mode"},
      {nil, "AC output voltage and frequency"},
      {nil, "AC input cutoff power"}
    ],
    2 => [
      {nil, "Battery heating mode"},
      {nil, "Discharge and charge restrictions"},
      {nil, "Output port memory"},
      {nil, "AC charging reservation"},
      {nil, "AC Generator Charging Mode"}
    ]
  }

  @doc "The speeds of the AC charge, in %."
  def speeds, do: @speeds

  @doc "The question before a switch changes a part of a station of a hub."
  def confirm_text(%{state: "on", name: name}), do: "Turn the #{name} off?"
  def confirm_text(%{name: name}), do: "Turn the #{name} on?"

  attr :station, :map,
    required: true,
    doc: "the station of an item (`DIYWeb.MakerLink.station/2`)"

  attr :item, :string, required: true, doc: "the id of the item"

  @doc "The two screens in the panel of a station, until the station has its own screen."
  def controls(assigns) do
    ~H"""
    <div id="hub-screens" class="flex flex-col gap-2">
      <.screen id="hub-io-screen">
        <.io station={@station} item={@item} />
      </.screen>
      <.screen :if={@station.rules} id="hub-automation-screen">
        <.automation station={@station} />
      </.screen>
    </div>
    """
  end

  attr :id, :string, required: true
  slot :inner_block, required: true

  @doc "A dark screen of 300 by 206 px."
  def screen(assigns) do
    ~H"""
    <div id={@id} class="h-[206px] w-[300px] overflow-hidden rounded-lg bg-neutral-950 p-1 text-white">
      {render_slot(@inner_block)}
    </div>
    """
  end

  attr :station, :map,
    required: true,
    doc: "the station of an item (`DIYWeb.MakerLink.station/2`)"

  attr :item, :string, required: true, doc: "the id of the item"

  attr :back, :any,
    default: nil,
    doc: "the key Back of the screen (`Phoenix.LiveView.JS`), or none"

  @doc """
  The screen Input and Output Settings: a list of settings on two pages,
  and the page of the AC Charging Speed.
  """
  def io(assigns) do
    io = assigns.station.io || %{page: 1, detail: nil}
    assigns = assign(assigns, io: io, rows: @io_rows[io.page])

    ~H"""
    <div id="hub-io" class="flex h-full gap-1 text-[11px]">
      <div :if={@io.detail == nil} class="flex w-12 flex-col gap-1">
        <button
          type="button"
          id="hub-io-up"
          class="hub-key flex-1"
          aria-label="Page up"
          phx-click="hub_io"
          phx-value-page="1"
          disabled={@io.page == 1}
        >
          <.icon name="hero-chevron-up" class="size-4" />
        </button>
        <span id="hub-io-page" class="text-center">{@io.page}/2</span>
        <button
          type="button"
          id="hub-io-down"
          class="hub-key flex-1"
          aria-label="Page down"
          phx-click="hub_io"
          phx-value-page="2"
          disabled={@io.page == 2}
        >
          <.icon name="hero-chevron-down" class="size-4" />
        </button>
        <.back :if={@back} id="hub-io-back" click={@back} />
      </div>
      <ul :if={@io.detail == nil} id="hub-io-list" class="flex flex-1 flex-col gap-1">
        <li :for={{part, name} <- @rows} class="flex-1">
          <button
            :if={part == "charge" and @station.charge}
            type="button"
            id="hub-io-charge"
            class="hub-row"
            phx-click="hub_io"
            phx-value-detail="charge"
          >
            <span>{name}</span>
            <span class="text-orange-400">{round(@station.charge.value)} %</span>
            <.icon name="hero-chevron-right" class="size-3" />
          </button>
          <div
            :if={part != "charge" or @station.charge == nil}
            class="hub-row opacity-60"
            title="It changes on the station."
          >
            <span>{name}</span>
            <span class="text-orange-400" aria-label="Not known">-</span>
          </div>
        </li>
      </ul>
      <.charge :if={@io.detail == "charge" and @station.charge} station={@station} item={@item} />
    </div>
    """
  end

  attr :station, :map, required: true
  attr :item, :string, required: true

  # The page of the AC Charging Speed: the speed and the key Set, which
  # asks first.
  defp charge(assigns) do
    charge = assigns.station.charge
    assigns = assign(assigns, charge: charge, shown: charge.pending || speed(charge.value))

    ~H"""
    <div class="flex w-12 flex-col justify-end">
      <.back id="hub-charge-back" click={JS.push("hub_io")} />
    </div>
    <form id="hub-charge-form" phx-submit="maker_charge" class="hub-panel flex flex-1 flex-col gap-2">
      <input type="hidden" name="item" value={@item} />
      <div class="flex items-start justify-between">
        <label for="hub-charge">AC Charging Speed</label>
        <details class="text-right">
          <summary class="cursor-pointer list-none" aria-label="Help">
            <.icon name="hero-question-mark-circle" class="size-4" />
          </summary>
          <p class="text-[10px]">The hub sets it on the home Wi-Fi, in steps of 10%.</p>
        </details>
      </div>
      <select
        id="hub-charge"
        name="value"
        class="hub-pill self-center"
        aria-describedby="hub-charge-state"
        disabled={@charge.pending != nil or not @charge.link}
      >
        <option :for={speed <- speeds()} value={speed} selected={speed == @shown}>
          {speed} %
        </option>
      </select>
      <p id="hub-charge-state" role="status" class="text-center text-[10px]">
        {charge_text(@charge)}
      </p>
      <button
        type="submit"
        id="hub-charge-set"
        class="hub-white mt-auto"
        data-confirm="Change the AC Charging Speed of the station?"
        disabled={@charge.pending != nil or not @charge.link}
      >
        Set
      </button>
    </form>
    """
  end

  # The step of 10 % next to a speed that the station tells.
  defp speed(value), do: round(value / 10) * 10

  @doc "The state of the speed of the AC charge, in words."
  def charge_text(%{pending: value}) when is_integer(value),
    do: "The home hub sets it to #{value}%."

  def charge_text(%{link: false}), do: "The home hub cannot reach the station now."

  def charge_text(%{error: error, value: value}) do
    now = "It is #{round(value)}%."
    if error, do: "#{DIYWeb.MakerLink.message(error, "hub")} #{now}", else: now
  end

  attr :station, :map,
    required: true,
    doc: "the station of an item of a hub (`DIYWeb.MakerLink.station/2`)"

  attr :back, :any,
    default: nil,
    doc: "the key Back of the screen (`Phoenix.LiveView.JS`), or none"

  @doc """
  The screen Automation: the rules of the station (1# to 4#), each with its
  switch, a key + for an empty place, the help (?), and the page of a rule
  with its conditions (If) and its tasks (Then).
  """
  def automation(assigns) do
    assigns = assign(assigns, rules: assigns.station.rules)

    ~H"""
    <div id="hub-automation" class="flex h-full flex-col gap-1 text-[11px]">
      <div class="flex min-h-0 flex-1 gap-1">
        <%= cond do %>
          <% @rules.draft -> %>
            <.editor rules={@rules} />
          <% @rules.help -> %>
            <.rules_help />
          <% true -> %>
            <.rule_list rules={@rules} back={@back} />
        <% end %>
      </div>
      <p :if={@rules.error} id="hub-rule-error" class="text-[10px] text-orange-300">{@rules.error}</p>
      <p :if={@rules.status} id="hub-rules-status" role="status" class="text-[10px]">
        {@rules.status}
      </p>
    </div>
    """
  end

  attr :rules, :map, required: true
  attr :back, :any, default: nil

  defp rule_list(assigns) do
    assigns =
      assign(assigns,
        slots:
          Enum.drop(1..HubRules.per_station()//1 |> Enum.to_list(), length(assigns.rules.list))
      )

    ~H"""
    <div class="flex w-12 flex-col gap-1">
      <button
        type="button"
        id="hub-rules-help"
        class="hub-key flex-1"
        aria-label="Help"
        phx-click="hub_rule_help"
      >
        <.icon name="hero-question-mark-circle" class="size-5" />
      </button>
      <.back :if={@back} id="hub-rules-back" click={@back} />
    </div>
    <p :if={not @rules.known} id="hub-rules-wait" class="hub-panel flex-1">
      The app waits for the rules of the hub.
    </p>
    <ul
      :if={@rules.known}
      id="hub-rule-list"
      class="flex flex-1 flex-col gap-1"
      aria-label={"Rules, #{@rules.on} on"}
    >
      <li :for={rule <- @rules.list} id={"hub-rule-#{rule.id}"} class="hub-row flex-1">
        <button
          type="button"
          id={"hub-rule-edit-#{rule.id}"}
          class="flex min-w-0 flex-1 items-center gap-1 text-left"
          phx-click="hub_rule_edit"
          phx-value-id={rule.id}
          disabled={@rules.busy}
        >
          <span class="font-bold">{rule.n}#</span>
          <span class="min-w-0 truncate text-[10px]">
            <span class="block truncate">If {rule.if_text}</span>
            <span class="block truncate">{rule.then_text}</span>
          </span>
        </button>
        <span id={"hub-rule-state-#{rule.id}"} class="sr-only">{rule.state_text}</span>
        <button
          type="button"
          id={"hub-rule-toggle-#{rule.id}"}
          role="switch"
          class="hub-toggle"
          aria-checked={to_string(rule.on)}
          aria-label={"Rule #{rule.n}"}
          aria-describedby={"hub-rule-state-#{rule.id}"}
          title={rule.state_text}
          phx-click="hub_rule_toggle"
          phx-value-id={rule.id}
          disabled={@rules.busy}
        ></button>
      </li>
      <li :for={n <- @slots} class="flex-1">
        <button
          type="button"
          id={"hub-rule-new-#{n}"}
          class="hub-row w-full justify-center"
          aria-label="New rule"
          phx-click="hub_rule_new"
          phx-value-key={@rules.device}
          disabled={@rules.busy or @rules.full}
        >
          <.icon name="hero-plus" class="size-4" />
        </button>
      </li>
    </ul>
    """
  end

  defp rules_help(assigns) do
    ~H"""
    <div
      id="hub-rules-help-text"
      class="hub-panel flex flex-1 flex-col gap-1 overflow-y-auto text-[10px]"
    >
      <p>
        The home hub checks these rules after each read of the station, each few seconds, also when no page is open.
      </p>
      <p>
        For each part, the first rule that matches sets it. A task that lowers the AC charging speed or turns a part off acts at once.
      </p>
      <p>
        A station has at most 4 rules here. Do not set the same rules on the station: the station checks its own rules once a minute.
      </p>
      <button type="button" id="hub-rules-help-back" class="hub-key mt-auto" phx-click="hub_rule_help">
        <.icon name="hero-arrow-uturn-left" class="size-4" /> Automation Instructions
      </button>
    </div>
    """
  end

  attr :rules, :map, required: true

  # The page of a rule: If and Then, as the screen of the station.
  defp editor(assigns) do
    assigns = assign(assigns, draft: assigns.rules.draft)

    ~H"""
    <div class="flex w-12 flex-col gap-1">
      <button
        type="button"
        id="hub-rule-reset"
        class="hub-key flex-1"
        aria-label="Reset"
        phx-click="hub_rule_reset"
      >
        <.icon name="hero-arrow-path" class="size-5" />
      </button>
      <button
        type="button"
        id="hub-rule-save"
        class="hub-key flex-1"
        aria-label="Save"
        phx-click="hub_rule_save"
        disabled={not @draft.ready or @rules.busy}
      >
        <.icon name="hero-check" class="size-5" />
      </button>
      <.back id="hub-rule-cancel" click={JS.push("hub_rule_cancel")} />
    </div>
    <div id="hub-rule-editor" class="hub-panel flex min-w-0 flex-1 flex-col gap-1">
      <div class="flex items-center justify-between">
        <span>Automation</span>
        <button
          :if={@draft.id}
          type="button"
          id="hub-rule-delete"
          class="text-[10px] underline"
          phx-click="hub_rule_delete"
          disabled={@rules.busy}
        >
          Delete
        </button>
      </div>
      <%= case @rules.adding do %>
        <% "condition" -> %>
          <.condition_form />
        <% "task" -> %>
          <.task_form />
        <% _none -> %>
          <div class="flex min-h-0 flex-1 gap-1">
            <.column
              id="hub-rule-if"
              title="If"
              cards={@draft.if_cards}
              kind="condition"
              add="Add condition"
              full={@draft.parts_full}
            />
            <.column
              id="hub-rule-then"
              title="Then"
              cards={@draft.then_cards}
              kind="task"
              add="Add task"
              full={@draft.tasks_full}
            />
          </div>
          <p :if={@draft.for > 0} id="hub-rule-for" class="text-[10px]">
            The conditions hold for {@draft.for} seconds first.
          </p>
      <% end %>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :cards, :list, required: true
  attr :kind, :string, required: true
  attr :add, :string, required: true
  attr :full, :boolean, required: true

  defp column(assigns) do
    ~H"""
    <div
      id={@id}
      class="flex min-w-0 flex-1 flex-col items-stretch gap-0.5 overflow-y-auto rounded bg-neutral-800 p-1"
    >
      <span class="text-center">{@title}</span>
      <%= for {card, index} <- Enum.with_index(@cards) do %>
        <span :if={index > 0} class="text-center text-[9px]">AND</span>
        <div class="flex items-center gap-1 rounded bg-orange-400 px-1 py-1 text-[10px] text-black">
          <span class="flex-1">{card}</span>
          <button
            type="button"
            id={"#{@id}-drop-#{index}"}
            aria-label={"Take away #{card}"}
            phx-click="hub_rule_drop"
            phx-value-kind={@kind}
            phx-value-index={index}
          >
            <.icon name="hero-x-mark" class="size-3" />
          </button>
        </div>
      <% end %>
      <span :if={@cards != []} class="text-center text-[9px]">AND</span>
      <button
        type="button"
        id={"#{@id}-add"}
        class="rounded bg-teal-600 px-1 py-1 text-[10px]"
        phx-click="hub_rule_adding"
        phx-value-kind={@kind}
        disabled={@full}
      >
        + {@add}
      </button>
    </div>
    """
  end

  defp condition_form(assigns) do
    ~H"""
    <form
      id="hub-condition-form"
      phx-submit="hub_rule_condition"
      class="flex flex-1 flex-col gap-1 overflow-y-auto text-[10px]"
    >
      <label for="hub-condition-when">If</label>
      <select id="hub-condition-when" name="when" class="hub-input">
        <option :for={{value, name, unit} <- HubRules.numbers()} value={value}>
          {name} ({unit})
        </option>
        <option value="time">Time of the day</option>
      </select>
      <div class="flex gap-1">
        <label class="flex flex-1 flex-col">
          at least
          <input id="hub-condition-min" name="min" type="number" min="0" step="any" class="hub-input" />
        </label>
        <label class="flex flex-1 flex-col">
          under
          <input id="hub-condition-max" name="max" type="number" min="0" step="any" class="hub-input" />
        </label>
        <label class="flex flex-1 flex-col">
          for (s)
          <input
            id="hub-condition-for"
            name="for"
            type="number"
            min="0"
            max="3600"
            step="1"
            class="hub-input"
          />
        </label>
      </div>
      <label class="flex flex-col">
        time <input id="hub-condition-at" name="at" type="time" class="hub-input" />
      </label>
      <fieldset class="flex flex-wrap gap-1">
        <legend>days (none for each day)</legend>
        <label :for={{day, n} <- Enum.with_index(HubRules.days())}>
          <input type="checkbox" name="days[]" value={n} /> {day}
        </label>
      </fieldset>
      <div class="flex gap-1">
        <button type="submit" id="hub-condition-add" class="hub-white flex-1">Add</button>
        <button
          type="button"
          id="hub-condition-cancel"
          class="hub-key flex-1"
          phx-click="hub_rule_adding"
        >
          Cancel
        </button>
      </div>
    </form>
    """
  end

  defp task_form(assigns) do
    ~H"""
    <form id="hub-task-form" phx-submit="hub_rule_task" class="flex flex-1 flex-col gap-1 text-[10px]">
      <label for="hub-task-then">Then</label>
      <select id="hub-task-then" name="then" class="hub-input">
        <option :for={{value, text} <- HubRules.tasks()} value={value}>{text}</option>
      </select>
      <div class="mt-auto flex gap-1">
        <button type="submit" id="hub-task-add" class="hub-white flex-1">Add</button>
        <button type="button" id="hub-task-cancel" class="hub-key flex-1" phx-click="hub_rule_adding">
          Cancel
        </button>
      </div>
    </form>
    """
  end

  attr :id, :string, required: true
  attr :click, :any, required: true

  defp back(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      class="hub-key flex flex-1 flex-col items-center justify-center"
      phx-click={@click}
    >
      <.icon name="hero-arrow-uturn-left" class="size-4" />
      <span class="text-[9px]">Back</span>
    </button>
    """
  end
end
