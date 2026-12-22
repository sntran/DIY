defmodule DIYWeb.HubScreen do
  @moduledoc """
  The screen of a home hub, on the top of the model of its router on the
  stage (`DIYWeb.Screens`, `zoom`). The real router has no screen: the app
  draws one, as the touch screen of a station (`DIYWeb.StationScreen`).
  My rule (December 2026): the models of the devices are where the person
  sets up the devices of the house. The pages:

  - `home`: the state of the link to the hub, its version, its stations
    and its watches, what the hub does now, and the keys Scan, Sign in and
    Update.
  - `scan`: the devices on the network of the router (the command `scan`
    of the hub, `tools/diy-hub/scan.go`). A station of Pecron that the hub
    knows has its name: the name of its item in the house, else its name
    in the account.
  - `device`: one device of the scan, and what the person can do with it:
    link a station of Pecron to the hub or unlink it, make a new key of a
    station that Pecron gave no key of, sign in to Pecron, and watch the
    device from the router.
  - `sign_in`: the sign-in to the account of Pecron. The password goes to
    the hub, sealed (the hook), as from the card "Home hub". After a good
    sign-in, the browser offers to keep it (`assets/js/maker_link.js`).

  The page and the device are in the link of the hub (`DIYWeb.MakerLink`,
  the event `hub_page`).
  """
  use DIYWeb, :html

  alias DIY.{Build, Catalog}
  alias DIYWeb.MakerLink

  @pages ~w(home scan device sign_in)

  @doc "The pages of the screen."
  def pages, do: @pages

  attr :link, :map, default: nil, doc: "the link of the hub (`DIYWeb.MakerLink`), or `nil`"
  attr :build, :map, required: true, doc: "the build, for the names of the stations"

  @doc "The screen of the hub: the page that the person opened."
  def screen(assigns) do
    link =
      assigns.link ||
        %{state: "none", hub: nil, stations: nil, command: nil, command_id: nil, update: nil}

    connected = link.state == "connected"
    scan = link.hub && link.hub[:scan]
    devices = (scan && scan.devices) || []
    device = Enum.find(devices, &(&1.key == link[:hub_device]))

    # The stations of the last sign-in that Pecron gave no key of: the hub
    # asks Pecron for a new key ("Make a new key").
    setup = link.hub && link.hub[:setup]
    no_key = for d <- (setup && setup[:devices]) || [], !d[:ok] and !d[:linked], do: d[:key]

    page =
      cond do
        not connected -> "home"
        link[:hub_page] == "device" and is_nil(device) -> "scan"
        link[:hub_page] in @pages -> link.hub_page
        true -> "home"
      end

    assigns =
      assign(assigns,
        link: link,
        page: page,
        connected: connected,
        scan: scan,
        devices: Enum.map(devices, &named(&1, assigns.build)),
        device: device && named(device, assigns.build),
        new_key: device != nil and device.device_key != nil and device.device_key in no_key,
        waiting: MakerLink.waiting?(link),
        status: MakerLink.hub_status(link),
        back: JS.push("hub_page", value: %{page: "home"})
      )

    ~H"""
    <%!-- A page that is higher than the screen scrolls. --%>
    <div
      id="hub-screen"
      class="flex h-full flex-col gap-1 overflow-y-auto p-1 text-[11px]"
      data-page={@page}
    >
      <.home :if={@page == "home"} link={@link} connected={@connected} status={@status} />
      <.scan :if={@page == "scan"} scan={@scan} devices={@devices} waiting={@waiting} back={@back} />
      <.device
        :if={@page == "device"}
        device={@device}
        new_key={@new_key}
        waiting={@waiting}
        status={@status}
      />
      <.sign_in :if={@page == "sign_in"} link={@link} waiting={@waiting} back={@back} />
    </div>
    """
  end

  attr :link, :map, required: true
  attr :connected, :boolean, required: true
  attr :status, :string, default: nil

  defp home(assigns) do
    hub = assigns.link.hub || %{}
    watches = hub[:watch] || []

    assigns =
      assign(assigns,
        version: hub[:version],
        stations: length(assigns.link.stations || []),
        watches: length(watches),
        kept: Enum.sum_by(watches, &length(&1[:kept] || []))
      )

    ~H"""
    <div class="flex justify-between text-[10px] text-neutral-400">
      <span>Home hub{if @version, do: " #{@version}"}</span>
      <span id="hub-screen-state" class={@connected && "text-green-400"}>
        {state_text(@link.state)}
      </span>
    </div>
    <p :if={not @connected} id="hub-screen-pair" class="text-[11px]">
      This app is not paired with the hub. On the page of the hub at home, tap Open DIY.
    </p>
    <div :if={@connected} class="flex min-h-0 flex-1 flex-col gap-1">
      <p id="hub-screen-count" class="text-base font-bold">{count(@stations, "station")}</p>
      <p id="hub-screen-watch" class="text-[10px] text-neutral-300">
        {count(@watches, "device")} watched{if @kept > 0, do: ", #{count(@kept, "odd moment")} kept"}.
      </p>
      <.status text={@status} />
      <div class="mt-auto grid grid-cols-3 gap-1">
        <button
          type="button"
          id="hub-screen-scan"
          class="hub-white"
          phx-click={JS.push("hub_page", value: %{page: "scan"}) |> JS.push("maker_hub_scan")}
        >
          Scan
        </button>
        <button
          type="button"
          id="hub-screen-sign-in-key"
          class="hub-white"
          phx-click={JS.push("hub_page", value: %{page: "sign_in"})}
        >
          Sign in
        </button>
        <button
          type="button"
          id="hub-screen-update"
          class="hub-white"
          phx-click="maker_update"
          phx-value-maker="hub"
          disabled={@link.update == "pending"}
        >
          Update
        </button>
      </div>
    </div>
    """
  end

  attr :scan, :map, default: nil
  attr :devices, :list, required: true
  attr :waiting, :boolean, required: true
  attr :back, :any, required: true

  defp scan(assigns) do
    ~H"""
    <div class="flex justify-between text-[10px] text-neutral-400">
      <span id="hub-screen-scan-title">
        {cond do
          @waiting -> "Scanning…"
          @scan -> "On your network: #{length(@devices)}"
          true -> "No scan yet"
        end}
      </span>
      <button type="button" id="hub-screen-back" phx-click={@back}>Back</button>
    </div>
    <ul id="hub-screen-devices" class="flex min-h-0 flex-1 flex-col gap-1 overflow-y-auto">
      <li :for={device <- @devices}>
        <button
          type="button"
          id={"hub-screen-device-#{device.key}"}
          class={["hub-row", device.maker && "is-known", device.linked && "is-linked"]}
          phx-click={JS.push("hub_page", value: %{page: "device", key: device.key})}
        >
          <span class="font-semibold">{device.title}</span>
          <span class="text-[10px] text-neutral-400">{device.note}</span>
        </button>
      </li>
    </ul>
    <button
      type="button"
      id="hub-screen-rescan"
      class="hub-white"
      phx-click="maker_hub_scan"
      disabled={@waiting}
    >
      {if @scan, do: "Scan again", else: "Scan"}
    </button>
    """
  end

  attr :device, :map, required: true
  attr :new_key, :boolean, required: true
  attr :waiting, :boolean, required: true
  attr :status, :string, default: nil

  defp device(assigns) do
    ~H"""
    <div class="flex justify-between text-[10px] text-neutral-400">
      <span id="hub-screen-device-title" class="font-semibold text-neutral-100">{@device.title}</span>
      <button
        type="button"
        id="hub-screen-back"
        phx-click={JS.push("hub_page", value: %{page: "scan"})}
      >
        Back
      </button>
    </div>
    <p id="hub-screen-device-note" class="text-[10px] text-neutral-300">{@device.note}.</p>
    <p class="text-[10px] text-neutral-400">
      {@device.mac}{if @device.ip, do: " · #{@device.ip}"}{if @device.signal,
        do: " · #{@device.signal} dBm"}
    </p>
    <.status text={@status} />
    <div class="mt-auto flex flex-col gap-1">
      <button
        :if={@device.maker && not @device.linked && @device.device_key && not @new_key}
        type="button"
        id="hub-screen-link"
        class="hub-white"
        phx-click={JS.push("maker_hub_link", value: %{keys: [@device.device_key]})}
        disabled={@waiting}
      >
        Link to the hub
      </button>
      <%!-- Pecron gave no key of this station at the last sign-in. --%>
      <button
        :if={@new_key}
        type="button"
        id="hub-screen-new-key"
        class="hub-white"
        phx-click="maker_hub_new_key"
        phx-value-key={@device.device_key}
        disabled={@waiting}
        data-confirm="Pecron makes a new key for this station, and its old key stops. Make a new key?"
      >
        Make a new key
      </button>
      <button
        :if={@device.linked && @device.device_key}
        type="button"
        id="hub-screen-unlink"
        class="hub-white"
        phx-click="maker_hub_unlink"
        phx-value-key={@device.device_key}
        disabled={@waiting}
      >
        Unlink
      </button>
      <button
        :if={not @device.linked}
        type="button"
        id="hub-screen-device-sign-in"
        class="hub-white"
        phx-click={JS.push("hub_page", value: %{page: "sign_in"})}
      >
        Sign in to Pecron
      </button>
      <button
        type="button"
        id="hub-screen-watch"
        class="hub-white"
        phx-click={if(@device.watched, do: "maker_hub_unwatch", else: "maker_hub_watch")}
        phx-value-key={@device.key}
        disabled={@waiting}
      >
        {if @device.watched, do: "Stop the watch", else: "Watch it"}
      </button>
    </div>
    """
  end

  attr :link, :map, required: true
  attr :waiting, :boolean, required: true
  attr :back, :any, required: true

  defp sign_in(assigns) do
    setup = assigns.link.hub && assigns.link.hub[:setup]
    assigns = assign(assigns, :done, setup && setup.cmd == "sign_in" && setup)

    ~H"""
    <%!-- The page fits the small screen: the region is in the top row, and
      the fields have their names as hidden labels. The browser does not
      send the form with an empty field (required). --%>
    <form
      id="hub-screen-sign-in"
      phx-submit={JS.dispatch("maker:hub_sign_in")}
      class="flex flex-1 flex-col gap-1"
    >
      <div class="flex items-center justify-between gap-1 text-[10px] text-neutral-400">
        <span>Pecron</span>
        <select
          name="region"
          aria-label="Where you made the Pecron account"
          class="min-w-0 rounded bg-neutral-100 px-1 text-[10px] text-black"
        >
          <option value="na">North America</option>
          <option value="eu">Europe</option>
        </select>
        <button type="button" id="hub-screen-back" phx-click={@back}>Back</button>
      </div>
      <input type="hidden" name="maker" value="pecron" />
      <label>
        <span class="sr-only">Email</span>
        <input
          name="email"
          type="email"
          autocomplete="username"
          placeholder="Email"
          required
          class="w-full rounded bg-neutral-100 px-1 py-0.5 text-[11px] text-black"
        />
      </label>
      <label>
        <span class="sr-only">Password</span>
        <input
          name="password"
          type="password"
          autocomplete="current-password"
          placeholder="Password"
          required
          class="w-full rounded bg-neutral-100 px-1 py-0.5 text-[11px] text-black"
        />
      </label>
      <p id="hub-screen-sign-in-state" role="status" class="text-[10px] text-neutral-300">
        {sign_in_text(@waiting, @done)}
      </p>
      <button class="hub-white mt-auto" disabled={@waiting}>Connect</button>
    </form>
    """
  end

  attr :text, :string, default: nil

  # What the hub does for the person: the command that waits, its end, or
  # the update (`DIYWeb.MakerLink.hub_status/1`).
  defp status(assigns) do
    ~H"""
    <p :if={@text} id="hub-screen-status" role="status" class="text-[10px] text-amber-200">
      {@text}
    </p>
    """
  end

  # The words of the sign-in: it goes, it failed, or it found stations.
  defp sign_in_text(true, _setup), do: "The hub signs in…"
  defp sign_in_text(false, %{state: "failed", error: error}), do: error || "The sign-in failed."

  defp sign_in_text(false, %{state: "done", devices: devices}),
    do: "Signed in: #{count(length(devices), "station")}. Scan again to find them."

  defp sign_in_text(false, _setup), do: "After a good sign-in, your browser can keep it."

  # A device of the scan, with its name and a note: the item of the house
  # that is linked to it, else its name in the account of Pecron, else its
  # name on the network, else its address.
  defp named(device, build) do
    item = item_of(build, device)

    title =
      cond do
        item -> item
        device.name -> device.name
        device.host -> device.host
        device.ip -> "Device #{device.ip}"
        true -> device.mac || device.key
      end

    note =
      cond do
        device.maker && device.linked -> "Pecron · linked to the hub"
        device.maker -> "Pecron · not linked"
        device.wifi -> "Maker not known · Wi-Fi"
        true -> "Maker not known"
      end

    Map.merge(device, %{title: title, note: note})
  end

  # The name and the room of the item of the house whose unit is this
  # station of the hub (`DIY.Build`, the units).
  defp item_of(build, %{device_key: key}) when is_binary(key) do
    with {id, _unit} <- Enum.find(build.units, fn {_id, unit} -> unit == "hub:" <> key end),
         {:ok, item} <- Build.item(build, id),
         {:ok, room} <- Build.room(build, item.room) do
      "#{Catalog.name(item)} in #{room.name}"
    else
      _none -> nil
    end
  end

  defp item_of(_build, _device), do: nil

  defp state_text("connected"), do: "Connected"
  defp state_text(state) when state in ~w(loading connecting), do: "Connecting"
  defp state_text("offline"), do: "No news"
  defp state_text(_state), do: "Not paired"

  defp count(1, word), do: "1 #{word}"
  defp count(n, word), do: "#{n} #{word}s"
end
