defmodule DIYWeb.StationScreen do
  @moduledoc """
  The touch screen of a station of a home hub, on the front of its model on
  the stage (`DIYWeb.Stage`, `zoom`). It has the pages of the screen of an
  F5000LFP (its user manual, F5000 LFP-EN-V1.4), with the live numbers of
  the hub:

  - `home`: the first home screen. The battery level and its voltage, the
    DC input and the AC input, the DC output and the AC output, and the
    time until the battery is empty or full. The key Menu, and the key that
    goes to the second home screen.
  - `control`: the second home screen, the Control Center. The AC outlets
    and the DC outlets, each with its switch. A change asks first.
  - `menu`: Input and Output Settings, Automation, and Home hub.
  - `io` and `automation`: the screens of `DIYWeb.StationControls`.
  - `hub`: the link of the station to the home hub.

  A station with no link shows its stations of the home hub to link to,
  or says how to get one.

  The screen is 300 by 205 px. The page is in the link of the hub
  (`DIYWeb.MakerLink`, the event `station_page`).
  """
  use DIYWeb, :html

  alias DIYWeb.{Format, MakerLink, StationControls}

  @pages ~w(home control menu io automation hub)

  @doc "The pages of the screen."
  def pages, do: @pages

  attr :station, :map,
    default: nil,
    doc:
      "the station of an item of a home hub (`DIYWeb.MakerLink.station/2`), or `nil` with no link"

  attr :choices, :list,
    default: [],
    doc: "with no link: the stations of the home hub that the item can link to"

  attr :item, :string, required: true, doc: "the id of the item"
  attr :kwh, :any, default: nil, doc: "the energy of the battery of the station, in kWh"

  @doc "The touch screen of a station: the page that the person opened."
  def screen(%{station: nil} = assigns) do
    ~H"""
    <div
      id="station-screen"
      class="flex h-full flex-col items-center justify-center gap-2 p-2 text-center text-[11px]"
      data-page="unlinked"
    >
      <span class="font-semibold">Not linked</span>
      <span :if={@choices != []} class="text-[10px] text-neutral-400">
        Link it to your home hub to see its live numbers here.
      </span>
      <button
        :for={{choice, index} <- Enum.with_index(@choices)}
        type="button"
        id={"screen-link-#{index}"}
        class="hub-white px-3"
        phx-click="maker_link"
        phx-value-item={@item}
        phx-value-unit={choice.unit}
      >
        Link to {choice.name}
      </button>
      <span :if={@choices == []} id="screen-no-hub" class="text-[10px] text-neutral-400">
        Add your home hub to the room of its router and connect it. Then link this station to see it live.
      </span>
    </div>
    """
  end

  def screen(assigns) do
    page = if assigns.station[:screen] in @pages, do: assigns.station.screen, else: "home"
    page = if page == "automation" and is_nil(assigns.station.rules), do: "menu", else: page
    assigns = assign(assigns, page: page, menu: JS.push("station_page", value: %{page: "menu"}))

    ~H"""
    <div id="station-screen" class="flex h-full flex-col p-1 text-[11px]" data-page={@page}>
      <.home :if={@page == "home"} station={@station} kwh={@kwh} />
      <.control :if={@page == "control"} station={@station} item={@item} />
      <.menu :if={@page == "menu"} station={@station} />
      <StationControls.io :if={@page == "io"} station={@station} item={@item} back={@menu} />
      <StationControls.automation :if={@page == "automation"} station={@station} back={@menu} />
      <.hub :if={@page == "hub"} station={@station} />
    </div>
    """
  end

  attr :station, :map, required: true
  attr :kwh, :any, required: true

  # The first home screen.
  defp home(assigns) do
    details = Map.new(assigns.station.details || [], &{&1.part, &1.text})
    battery = assigns.station.battery

    assigns =
      assign(assigns,
        details: details,
        battery: battery,
        ring: if(is_number(battery), do: min(max(battery, 0), 100), else: 0),
        time: time_text(assigns.station, assigns.kwh)
      )

    ~H"""
    <div class="flex items-center justify-between text-[10px] text-neutral-400">
      <span class="flex gap-1">
        <span
          :for={switch <- @station.switches}
          :if={switch.state in ~w(on off)}
          id={"screen-pill-#{switch.part}"}
          class={["screen-pill", switch.state == "on" && "is-on"]}
        >
          {String.upcase(switch.part)}
        </span>
      </span>
      <span id="screen-live">{live_text(@station)}</span>
    </div>
    <p
      :if={@station[:problem]}
      id="screen-problem"
      class="line-clamp-2 text-[10px] text-orange-300"
    >
      The hub cannot read it: {@station.problem}
    </p>
    <div class="flex min-h-0 flex-1 items-center gap-2">
      <div class="flex flex-col items-center">
        <svg viewBox="0 0 80 80" class="size-[78px]" role="img" aria-labelledby="screen-battery">
          <circle cx="40" cy="40" r="32" fill="none" stroke="#262626" stroke-width="8" />
          <circle
            cx="40"
            cy="40"
            r="32"
            fill="none"
            stroke="#38bdf8"
            stroke-width="8"
            stroke-linecap="round"
            pathLength="100"
            stroke-dasharray={"#{@ring} 100"}
            transform="rotate(-90 40 40)"
          />
          <text
            id="screen-battery"
            x="40"
            y="46"
            text-anchor="middle"
            font-size="18"
            font-weight="700"
            fill="currentColor"
          >
            {percent(@battery)}
          </text>
        </svg>
        <span id="screen-volts" class="text-[10px] text-neutral-400">{@details["volts"] || "-"}</span>
      </div>
      <dl class="grid flex-1 grid-cols-2 gap-1">
        <div class="screen-tile text-green-300">
          <dt>DC Input</dt>
          <dd id="screen-solar">{@details["solar"] || "-"}</dd>
        </div>
        <div class="screen-tile text-green-300">
          <dt>AC Input</dt>
          <dd id="screen-grid">{@details["grid"] || "-"}</dd>
        </div>
        <div class="screen-tile text-amber-300">
          <dt>DC Output</dt>
          <dd id="screen-dc_out">{@details["dc_out"] || "-"}</dd>
        </div>
        <div class="screen-tile text-amber-300">
          <dt>AC Output</dt>
          <dd id="screen-ac_out">{@details["ac_out"] || "-"}</dd>
        </div>
      </dl>
    </div>
    <div class="flex items-center justify-between gap-1">
      <span id="screen-time" class="text-[10px] text-neutral-300">{@time}</span>
      <span class="flex gap-1">
        <button
          type="button"
          id="screen-control"
          class="hub-key px-2"
          aria-label="Control Center"
          phx-click={JS.push("station_page", value: %{page: "control"})}
        >
          <.icon name="hero-arrows-right-left" class="size-4" />
        </button>
        <button
          type="button"
          id="screen-menu"
          class="hub-key px-3"
          phx-click={JS.push("station_page", value: %{page: "menu"})}
        >
          Menu
        </button>
      </span>
    </div>
    """
  end

  attr :station, :map, required: true
  attr :item, :string, required: true

  # The second home screen: the Control Center, with the switches of the
  # outlets. A switch asks first, as in the panel.
  defp control(assigns) do
    assigns =
      assign(assigns, switches: Enum.filter(assigns.station.switches, &(&1.state != "none")))

    ~H"""
    <div class="flex items-center justify-between">
      <span class="font-semibold">Control Center</span>
      <button
        type="button"
        id="screen-home"
        class="hub-key px-2"
        aria-label="Home screen"
        phx-click={JS.push("station_page", value: %{page: "home"})}
      >
        <.icon name="hero-arrows-right-left" class="size-4" />
      </button>
    </div>
    <p :if={@switches == []} id="screen-no-switch" class="flex-1 pt-2 text-neutral-400">
      The station does not tell the state of its outlets.
    </p>
    <ul :if={@switches != []} class="flex flex-1 flex-col justify-center gap-2">
      <li :for={switch <- @switches} class="hub-panel flex flex-col gap-0.5">
        <span class="flex items-center justify-between">
          <span id={"screen-#{switch.part}-label"}>{switch.name}</span>
          <button
            type="button"
            id={"screen-switch-#{switch.part}"}
            role="switch"
            class="stage-switch"
            aria-labelledby={"screen-#{switch.part}-label"}
            aria-describedby={"screen-#{switch.part}-state"}
            aria-checked={to_string(switch.state == "on")}
            disabled={switch.state not in ~w(on off) or switch.pending != nil or switch.link == false}
            data-confirm={StationControls.confirm_text(switch)}
            phx-click="maker_switch"
            phx-value-item={@item}
            phx-value-maker="hub"
            phx-value-part={switch.part}
            phx-value-on={to_string(switch.state != "on")}
          ></button>
        </span>
        <span id={"screen-#{switch.part}-state"} role="status" class="text-[10px] text-neutral-400">
          {MakerLink.switch_text(switch, "hub")}
        </span>
      </li>
    </ul>
    """
  end

  attr :station, :map, required: true

  # The Menu: the screens that DIY has.
  defp menu(assigns) do
    ~H"""
    <div class="flex items-center justify-between">
      <span class="font-semibold">Menu</span>
      <button
        type="button"
        id="screen-menu-back"
        class="hub-key px-2"
        aria-label="Home screen"
        phx-click={JS.push("station_page", value: %{page: "home"})}
      >
        <.icon name="hero-arrow-uturn-left" class="size-4" />
      </button>
    </div>
    <div class="grid flex-1 grid-cols-2 gap-1 pt-1">
      <button
        type="button"
        id="screen-menu-io"
        class="hub-panel flex flex-col items-start justify-center gap-0.5 text-left"
        phx-click={JS.push("station_page", value: %{page: "io"})}
      >
        <span class="font-semibold">Input Output Settings</span>
        <span class="text-[10px] text-neutral-400">The AC charging speed</span>
      </button>
      <button
        :if={@station.rules}
        type="button"
        id="screen-menu-automation"
        class="hub-panel flex flex-col items-start justify-center gap-0.5 text-left"
        phx-click={JS.push("station_page", value: %{page: "automation"})}
      >
        <span class="font-semibold">Automation</span>
        <span class="text-[10px] text-neutral-400">Rules that the hub runs</span>
      </button>
      <button
        type="button"
        id="screen-menu-hub"
        class="hub-panel flex flex-col items-start justify-center gap-0.5 text-left"
        phx-click={JS.push("station_page", value: %{page: "hub"})}
      >
        <span class="font-semibold">Home hub</span>
        <span class="text-[10px] text-neutral-400">Where the numbers come from</span>
      </button>
    </div>
    """
  end

  attr :station, :map, required: true

  # The link of the station to the home hub.
  defp hub(assigns) do
    ~H"""
    <div class="flex items-center justify-between">
      <span class="font-semibold">Home hub</span>
      <button
        type="button"
        id="screen-hub-back"
        class="hub-key px-2"
        aria-label="Menu"
        phx-click={JS.push("station_page", value: %{page: "menu"})}
      >
        <.icon name="hero-arrow-uturn-left" class="size-4" />
      </button>
    </div>
    <dl id="screen-hub" class="flex flex-1 flex-col justify-center gap-1">
      <div class="hub-panel flex justify-between gap-2">
        <dt>Station</dt>
        <dd class="truncate">{@station.name || @station.device}</dd>
      </div>
      <div class="hub-panel flex justify-between gap-2">
        <dt>Numbers</dt>
        <dd>{live_text(@station)}</dd>
      </div>
      <div class="hub-panel flex justify-between gap-2">
        <dt>Link</dt>
        <dd>{if @station.online, do: "Connected", else: "Not connected"}</dd>
      </div>
      <div :if={@station[:problem]} class="hub-panel flex flex-col">
        <dt>Problem</dt>
        <dd id="screen-hub-problem" class="text-orange-300">{@station.problem}</dd>
      </div>
    </dl>
    """
  end

  # The state of the numbers, in a few words.
  defp live_text(%{online: true, reachable: true, known: true}), do: "Live"
  defp live_text(%{last_numbers: true}), do: "Last numbers"
  defp live_text(_station), do: "No numbers yet"

  defp percent(value) when is_number(value), do: "#{round(value)}%"
  defp percent(_value), do: "-"

  @doc """
  The time until the battery is empty (more power out than in), or full
  (more power in than out), in words. It comes from the battery level, the
  power in and out, and the energy of the battery (kWh). It is empty when
  a number is not known, or when the power in and out are near the same.
  """
  def time_text(%{battery: b, input: i, output: o}, kwh)
      when is_number(b) and is_number(i) and is_number(o) and is_number(kwh) and kwh > 0 do
    wh = kwh * 1000
    net = o - i

    cond do
      net > 5 and b > 0 -> "About #{duration(b / 100 * wh / net)} left"
      net < -5 and b < 100 -> "Full in about #{duration((100 - b) / 100 * wh / -net)}"
      true -> ""
    end
  end

  def time_text(_station, _kwh), do: ""

  # Hours as hours and minutes, to 10 minutes. A long time is in hours.
  defp duration(hours) when hours >= 48, do: "#{Format.int(round(hours))} h"

  defp duration(hours) do
    minutes = max(10, round(hours * 6) * 10)

    case {div(minutes, 60), rem(minutes, 60)} do
      {0, m} -> "#{m} min"
      {h, 0} -> "#{h} h"
      {h, m} -> "#{h} h #{m} min"
    end
  end
end
