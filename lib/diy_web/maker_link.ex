defmodule DIYWeb.MakerLink do
  @moduledoc """
  The LiveView part of the direct link to the cloud of the maker of a
  power station, for a person with no Home Assistant. The hook `MakerLink`
  of the page (`assets/js/maker_link.js`) keeps the token of Pecron, or
  the keys of EcoFlow, on the device. It reads the stations of Pecron
  through the relay of the app (`DIYWeb.RelayController`). It reads the
  stations of EcoFlow directly from the page (`assets/js/ecoflow.js`). It
  reads the stations of a home hub of the person (`assets/js/hub.js`):
  the hub sends them sealed to the relay of the app (`relay.js`), and the
  page opens them with the pairing code of the hub. The LiveView never
  sees the token, the keys or the pairing code. The TLA+ model
  `specs/MakerLink.tla` checks the rules of the hook.

  A LiveView with `on_mount DIYWeb.MakerLink` gets two assigns:

  - `:makers`: for each maker (`"pecron"`, `"ecoflow"` and `"hub"`), the state of the link and the
    error of the last step (`message/2`). The states are `loading`,
    `none`, `connecting`, `connected`, `offline` and `refused`. It also has
    the stations of the account (`nil` before the hook tells them). It
    also keeps the switches of each station of the last list
    (`switches`), also when a new token makes the stations `nil`. So a
    switch does not come and go while the page waits for a new list. For
    EcoFlow, it has the region of the last keys (`region`), so that the
    form shows it again. The region is not a key.
  - `:maker_control`: for each part of a station (`{maker, device,
    part}`), a control that waits for its end (`{:pending, on}`). Or it
    has the error of the last control (`{:error, error}`).

  The key Connect of the card (`card/1`) sends the DOM event
  `maker:connect` to the hook with the form (`JS.dispatch/1`). So the token
  does not go to the LiveView. The events of the page are
  `maker_disconnect`, `maker_update` (a home hub) and the switches of a
  station (`control/5`).
  """
  use DIYWeb, :html

  alias DIY.{Build, HomeAssistant, Pecron}
  alias DIYWeb.{Format, HubRules}
  alias Phoenix.LiveView

  @makers ~w(pecron ecoflow hub)
  @names %{"pecron" => "Pecron", "ecoflow" => "EcoFlow", "hub" => "Home hub"}
  @states ~w(none connecting connected offline refused)
  # The last four come from a home hub, for a change of a part of a
  # station (tools/diy-hub/control.go).
  @errors ~w(format storage token denied unreachable offline timeout failed crypto refused unchanged unknown station)
  @numbers ~w(battery input output)
  # More numbers of a station, for its panel, when the maker gives them (a
  # home hub does): each input and output, and the voltage of the battery.
  @details [
    {"solar", "Solar in"},
    {"grid", "AC in"},
    {"ac_out", "AC out"},
    {"dc_out", "DC out"},
    {"volts", "Battery voltage"}
  ]
  # The switches of a station of each maker, with their names. The DC part
  # of EcoFlow is its 12 V outlets only, as in DIYWeb.HomeAssistant.
  @switches %{
    "pecron" => [{"ac", "AC outlets"}, {"dc", "DC outlets"}],
    "ecoflow" => [{"ac", "AC outlets"}, {"dc", "12 V outlets"}],
    # A home hub changes the outlets on the home network
    # (tools/diy-hub/control.go).
    "hub" => [{"ac", "AC outlets"}, {"dc", "DC outlets"}]
  }
  @switch_parts ~w(ac dc)

  # The regions of EcoFlow, as HOSTS of assets/js/ecoflow.js.
  @regions [{"americas", "Americas"}, {"europe", "Europe"}]

  # The most stations of one account, and the longest name or model, that
  # the page takes from the hook.
  @max_stations 100
  @max_text 200

  @doc false
  def on_mount(:default, _params, _session, socket) do
    makers =
      Map.new(
        @makers,
        &{&1,
         %{
           state: "loading",
           error: nil,
           stations: nil,
           switches: %{},
           region: nil,
           update: nil,
           hub: nil,
           command: nil,
           command_id: nil,
           rules_sent: false,
           rule_error: nil,
           rule_draft: nil,
           rule_adding: nil,
           rule_help: false,
           io_page: 1,
           io_detail: nil,
           screen_page: "home",
           hub_page: "home",
           hub_device: nil,
           paired: false
         }}
      )

    socket =
      socket
      |> assign(makers: makers, maker_control: %{})
      |> LiveView.attach_hook(:maker_link, :handle_event, &handle_event/3)

    {:cont, socket}
  end

  @doc "The name of a maker."
  def name(maker), do: Map.fetch!(@names, maker)

  @doc "The names of the makers of a list, one time each: \"Pecron and EcoFlow\"."
  def names(makers), do: makers |> Enum.uniq() |> Enum.map_join(" and ", &name/1)

  @doc """
  Asks the hook to turn the AC or DC outlets of a station on or off
  (`maker:control`). The control waits for its end (`maker:control_done`).
  """
  def control(socket, maker, device, part, on) when is_boolean(on) do
    socket
    |> assign(
      :maker_control,
      Map.put(socket.assigns.maker_control, {maker, device, part}, {:pending, on})
    )
    |> LiveView.push_event("maker:control", %{maker: maker, device: device, part: part, on: on})
  end

  @doc """
  Asks the hook to set the speed of the AC charge of a station of a home
  hub, in % (`maker:control`, the part `charge`). The control waits for
  its end (`maker:control_done`), as a switch.
  """
  def control_charge(socket, device, value) when value in 0..100//10 do
    socket
    |> assign(
      :maker_control,
      Map.put(socket.assigns.maker_control, {"hub", device, "charge"}, {:pending, value})
    )
    |> LiveView.push_event("maker:control", %{
      maker: "hub",
      device: device,
      part: "charge",
      value: value
    })
  end

  @doc """
  The unit of an item and its station, for the panel, or `nil`: the item
  has a link to a unit (`DIY.Build.link_unit/3`). It has the maker, the
  device, and the parts as in `DIYWeb.HomeAssistant.station/2`: the
  numbers, `known`, `online` (the link is connected) and the switches. It
  also has the state of the link and its error. `found` tells that the
  account has the station, and `reachable` that the maker can reach the
  station now. It has the name
  of the station in the account (`name`), or `nil`. `last_numbers` is
  true when the station has a known number: only then the part tells
  that these are its last numbers. Each switch has
  `link`: with the link not connected, a switch does not work. With no
  stations, the switches of the last list stay (`"none"` for a part that
  the station does not have). Before the first list, the station has no
  switches: the page does not know them. A switch of the last list of a
  station that the maker cannot reach now is `"unavailable"`, also with
  no state.

  A home hub is as a router: a station that the hub reads is the station
  of the item with no link of the same model (`auto`), when the hub reads
  one station of that model and the house has one such item. So the
  person does not link it on each device.
  """
  def station(%{build: build} = assigns, item_id) do
    case build.units[item_id] do
      unit when is_binary(unit) -> station(assigns, unit, false)
      nil -> (unit = auto_unit(assigns, item_id)) && station(assigns, unit, true)
    end
  end

  # The station of the hub of the same model as the item, when it is the
  # only one on each side.
  defp auto_unit(%{build: build, makers: makers} = assigns, item_id) do
    with %{stations: [_ | _] = stations} <- makers["hub"],
         {:ok, %{type: "power_station", params: %{"model" => model}}} <-
           Build.item(build, item_id),
         [station] <- Enum.filter(stations, &(model(assigns, "hub:#{&1["id"]}") == model)),
         unit = "hub:#{station["id"]}",
         nil <- Build.unit_item(build, unit),
         [_item] <-
           Enum.filter(
             build.items,
             &(&1.type == "power_station" and &1.params["model"] == model and
                 not Map.has_key?(build.units, &1.id))
           ) do
      unit
    else
      _no_match -> nil
    end
  end

  defp station(%{makers: makers, maker_control: controls}, unit, auto) do
    with [maker, device] when maker in @makers <- String.split(unit, ":", parts: 2) do
      link = makers[maker]
      online = link.state == "connected"
      parts = Enum.find(link.stations || [], &(&1["id"] == device))
      known = link.switches[device]

      switches =
        for {part, name} <- @switches[maker], known != nil do
          {pending, error} = pending(controls[{maker, device, part}])

          state =
            cond do
              parts -> switch_state(parts, part, known)
              part in known -> nil
              true -> "none"
            end

          %{
            part: part,
            name: name,
            online: online,
            link: online,
            state: state,
            pending: pending,
            error: error
          }
        end

      numbers = Map.new(@numbers, &{String.to_atom(&1), parts && parts[&1]})

      details =
        for {part, label} <- @details, value = parts && parts[part], value != nil do
          %{part: part, label: label, text: detail(part, value)}
        end

      Map.merge(numbers, %{
        charge: charge(maker, device, parts, online, controls),
        rules: if(maker == "hub", do: HubRules.view(link, device)),
        io: if(maker == "hub", do: %{page: link.io_page, detail: link.io_detail}),
        auto: auto,
        problem: parts && parts["problem"],
        screen: if(maker == "hub", do: link.screen_page),
        details: details,
        unit: unit,
        maker: maker,
        device: device,
        state: link.state,
        error: link.error,
        online: online,
        known: parts != nil,
        last_numbers: parts != nil and Enum.any?(@numbers, &(parts[&1] != nil)),
        found: link.stations == nil or parts != nil,
        name: parts && parts["name"],
        reachable: parts == nil or parts["online"] == true,
        switches: switches
      })
    else
      _ -> nil
    end
  end

  # A switch of a station that the maker cannot reach: "unavailable". A
  # switch that the station does not have: "none". As in
  # DIYWeb.HomeAssistant.station/2.
  defp switch_state(parts, part, known) do
    cond do
      parts["online"] != true and (parts[part] != nil or part in known) -> "unavailable"
      parts[part] == nil -> "none"
      true -> parts[part]
    end
  end

  # The speed of the AC charge of a station of a home hub, or `nil`: the
  # station tells it. `value` is in %, and `pending` is the speed that a
  # control asks for.
  defp charge("hub", device, %{"charge" => value} = parts, online, controls)
       when is_number(value) do
    {pending, error} = pending(controls[{"hub", device, "charge"}])

    %{
      value: value,
      pending: pending,
      error: error,
      link: online and parts["online"] == true
    }
  end

  defp charge(_maker, _device, _parts, _online, _controls), do: nil

  defp pending({:pending, on}), do: {on, nil}
  defp pending({:error, error}), do: {nil, error}
  defp pending(nil), do: {nil, nil}

  @doc """
  The stations of the account that an item can link to: the stations of a
  connected link that no item has. Each has its unit, its name and its
  model.
  """
  def choices(%{build: build, makers: makers}) do
    for maker <- @makers,
        makers[maker].state == "connected",
        station <- makers[maker].stations || [],
        unit = "#{maker}:#{station["id"]}",
        Build.unit_item(build, unit) == nil do
      %{unit: unit, name: station["name"] || name(maker), model: station["model"], maker: maker}
    end
  end

  @doc """
  The model of the catalog for the station of a unit
  (`DIY.HomeAssistant.station_model/2`), or `nil`.
  """
  def model(%{makers: makers}, unit) do
    [maker, device] = String.split(unit, ":", parts: 2)
    station = Enum.find(makers[maker].stations || [], &(&1["id"] == device))
    station && HomeAssistant.station_model(catalog_maker(maker), station["model"])
  end

  # The maker of the catalog for the stations of a maker. A home hub reads
  # stations of Pecron today.
  defp catalog_maker("hub"), do: "pecron"
  defp catalog_maker(maker), do: maker

  @doc false
  def handle_event("maker:status", %{"maker" => maker, "state" => state} = params, socket)
      when maker in @makers and state in @states do
    error = if params["error"] in @errors, do: params["error"]
    old_link = socket.assigns.makers[maker]
    region = if params["region"] in regions(), do: params["region"], else: old_link.region
    # A new token or a disconnect also ends the ask for an update of a hub,
    # and forgets the state of the hub and of its last command.
    fresh = state in ~w(none connecting)

    link = %{
      old_link
      | state: state,
        error: error,
        region: region,
        update: if(fresh, do: nil, else: old_link.update),
        hub: if(fresh, do: nil, else: old_link.hub),
        command: if(fresh, do: nil, else: old_link.command),
        command_id: if(fresh, do: nil, else: old_link.command_id),
        rules_sent: if(fresh, do: false, else: old_link.rules_sent),
        rule_error: if(fresh, do: nil, else: old_link.rule_error),
        rule_draft: if(fresh, do: nil, else: old_link.rule_draft),
        rule_adding: if(fresh, do: nil, else: old_link.rule_adding)
    }

    # The controls are only for a generation of the link: a new token or
    # a disconnect ends them. In a different state, a control that waits
    # gets its end from the hook, with its error.
    controls =
      if state in ~w(none connecting),
        do: Map.reject(socket.assigns.maker_control, fn {{m, _d, _p}, _v} -> m == maker end),
        else: socket.assigns.maker_control

    {:halt,
     assign(socket, makers: Map.put(socket.assigns.makers, maker, link), maker_control: controls)}
  end

  def handle_event("maker:status", _params, socket), do: {:halt, socket}

  # The stations of the account. A payload that the page cannot read
  # changes nothing. A new state of a switch ends the error of its last
  # control.
  def handle_event("maker:stations", %{"maker" => maker, "stations" => stations}, socket)
      when maker in @makers do
    case read_stations(stations) do
      :error ->
        {:halt, socket}

      stations ->
        old = socket.assigns.makers[maker].stations || []

        state = fn list, device, part ->
          Enum.find_value(list, &(&1["id"] == device && &1[part]))
        end

        controls =
          Map.reject(socket.assigns.maker_control, fn
            {{^maker, device, part}, {:error, _}} ->
              state.(stations || [], device, part) != state.(old, device, part)

            _control ->
              false
          end)

        # The switches of each station of a new list. With no list, the
        # switches of the last list stay.
        old_link = socket.assigns.makers[maker]

        switches =
          if stations,
            do: Map.new(stations, &{&1["id"], station_switches(&1, old_link.switches)}),
            else: old_link.switches

        link = %{old_link | stations: stations, switches: switches}

        {:halt,
         assign(socket,
           makers: Map.put(socket.assigns.makers, maker, link),
           maker_control: controls
         )}
    end
  end

  def handle_event("maker:stations", _params, socket), do: {:halt, socket}

  # The end of a control: only for a control that waits.
  def handle_event("maker:control_done", %{"maker" => maker} = params, socket)
      when maker in @makers do
    key = {maker, params["device"], params["part"]}
    error = params["error"]

    case socket.assigns.maker_control do
      %{^key => {:pending, _on}} = controls when error in [nil | @errors] ->
        controls =
          if error, do: Map.put(controls, key, {:error, error}), else: Map.delete(controls, key)

        {:halt, assign(socket, :maker_control, controls)}

      _controls ->
        {:halt, socket}
    end
  end

  def handle_event("maker:control_done", _params, socket), do: {:halt, socket}

  def handle_event("maker_disconnect", %{"maker" => maker}, socket) when maker in @makers,
    do: {:halt, LiveView.push_event(socket, "maker:disconnect", %{maker: maker})}

  def handle_event("maker_disconnect", _params, socket), do: {:halt, socket}

  # The key "Update the hub": the hook asks the hub, through the relay, to
  # update itself (docs/design.md, "The home hub"). Its end comes back as
  # "maker:update_done".
  def handle_event("maker_update", %{"maker" => "hub"}, socket) do
    case socket.assigns.makers["hub"] do
      %{state: "connected", update: update} = link when update != "pending" ->
        makers = Map.put(socket.assigns.makers, "hub", %{link | update: "pending"})

        {:halt,
         socket
         |> assign(makers: makers)
         |> LiveView.push_event("maker:update", %{maker: "hub"})}

      _link ->
        {:halt, socket}
    end
  end

  def handle_event("maker_update", _params, socket), do: {:halt, socket}

  def handle_event("maker:update_done", %{"maker" => "hub"} = params, socket) do
    case socket.assigns.makers["hub"] do
      %{update: "pending"} = link ->
        update =
          case params["error"] do
            nil -> "asked"
            error when error in @errors -> error
            _error -> "failed"
          end

        makers = Map.put(socket.assigns.makers, "hub", %{link | update: update})
        {:halt, assign(socket, makers: makers)}

      _link ->
        {:halt, socket}
    end
  end

  def handle_event("maker:update_done", _params, socket), do: {:halt, socket}

  # The state of a hub (its version, and the state of the last command of
  # a page), from its sealed state. A payload that the page cannot read
  # changes nothing.
  def handle_event("maker:hub", %{"maker" => "hub", "hub" => hub}, socket) do
    case read_hub(hub) do
      :error ->
        {:halt, socket}

      hub ->
        link = socket.assigns.makers["hub"]
        {:halt, assign(socket, makers: Map.put(socket.assigns.makers, "hub", %{link | hub: hub}))}
    end
  end

  def handle_event("maker:hub", _params, socket), do: {:halt, socket}

  # The devices of the last sign-in to link to the hub, or one to unlink.
  # The hook seals the command for the hub (`maker:hub_command`).
  def handle_event("maker_hub_link", params, socket),
    do: hub_command(socket, "link", List.wrap(params["keys"]))

  def handle_event("maker_hub_unlink", %{"key" => key}, socket),
    do: hub_command(socket, "unlink", [key])

  def handle_event("maker_hub_unlink", _params, socket), do: {:halt, socket}

  # The watch of a device from the router of the hub: the hub never
  # connects to the device (tools/diy-hub/watch.go).
  def handle_event("maker_hub_watch", %{"key" => key}, socket),
    do: hub_command(socket, "watch", [key])

  def handle_event("maker_hub_unwatch", %{"key" => key}, socket),
    do: hub_command(socket, "unwatch", [key])

  def handle_event("maker_hub_" <> cmd, _params, socket) when cmd in ~w(watch unwatch),
    do: {:halt, socket}

  # A new key of a station that gave no key: the hub asks the cloud of the
  # maker for it. Only the person asks, one station at a time.
  def handle_event("maker_hub_new_key", %{"key" => key}, socket),
    do: hub_command(socket, "new_key", [key])

  def handle_event("maker_hub_new_key", _params, socket), do: {:halt, socket}

  # The start of a command of the hook (also a sign-in, which goes to the
  # hook only): the card shows that it goes.
  def handle_event("maker:command_start", %{"maker" => "hub"}, socket) do
    link = socket.assigns.makers["hub"]
    link = %{link | command: "pending", command_id: nil}
    {:halt, assign(socket, makers: Map.put(socket.assigns.makers, "hub", link))}
  end

  def handle_event("maker:command_start", _params, socket), do: {:halt, socket}

  # The end of a command: it went to the relay (with its id), or an error.
  # The hub tells what it did in its next state, with the same id.
  def handle_event("maker:command_done", %{"maker" => "hub"} = params, socket) do
    command =
      case params["error"] do
        nil -> "sent"
        error when error in @errors -> error
        _error -> "failed"
      end

    id = if key?(params["id"]), do: params["id"]
    link = %{socket.assigns.makers["hub"] | command: command, command_id: id}
    {:halt, assign(socket, makers: Map.put(socket.assigns.makers, "hub", link))}
  end

  def handle_event("maker:command_done", _params, socket), do: {:halt, socket}

  # The rules of a station of a hub, on the screen Automation
  # (DIYWeb.HubRules).
  def handle_event("hub_rule_toggle", %{"id" => id}, socket), do: HubRules.toggle(socket, id)

  def handle_event("hub_rule_" <> _rest = event, params, socket),
    do: HubRules.handle_event(event, params, socket)

  # The screen Input and Output Settings: its page (1 or 2), and the page
  # of the AC charging speed.
  def handle_event("hub_io", params, socket) do
    link = socket.assigns.makers["hub"]

    link =
      case params do
        %{"page" => page} when page in ~w(1 2) ->
          %{link | io_page: String.to_integer(page), io_detail: nil}

        %{"detail" => "charge"} ->
          %{link | io_detail: "charge"}

        _params ->
          %{link | io_detail: nil}
      end

    {:halt, assign(socket, makers: Map.put(socket.assigns.makers, "hub", link))}
  end

  # The page of the touch screen of a station of a hub
  # (DIYWeb.StationScreen). A new page starts at its first state.
  def handle_event("station_page", %{"page" => page}, socket) do
    link = socket.assigns.makers["hub"]

    link =
      if page in DIYWeb.StationScreen.pages(),
        do: %{link | screen_page: page, io_page: 1, io_detail: nil},
        else: link

    {:halt, assign(socket, makers: Map.put(socket.assigns.makers, "hub", link))}
  end

  # The page of the screen of the hub (DIYWeb.HubScreen), and the device of
  # the scan that the person picked.
  def handle_event("hub_page", %{"page" => page} = params, socket) do
    link = socket.assigns.makers["hub"]

    link =
      if page in DIYWeb.HubScreen.pages(),
        do: %{link | hub_page: page, hub_device: if(key?(params["key"]), do: params["key"])},
        else: link

    {:halt, assign(socket, makers: Map.put(socket.assigns.makers, "hub", link))}
  end

  # The scan of the network of the router (tools/diy-hub/scan.go).
  def handle_event("maker_hub_scan", _params, socket), do: hub_command(socket, "scan", [])

  # The link of the page of a hub (`#hub=`) paired this page: Rooms tells
  # where the hub is, or how to add it (`DIYWeb.Inside`), until the person
  # closes the note.
  def handle_event("maker:paired", _params, socket), do: {:halt, put_paired(socket, true)}
  def handle_event("maker_paired_close", _params, socket), do: {:halt, put_paired(socket, false)}

  def handle_event(_event, _params, socket), do: {:cont, socket}

  defp put_paired(socket, paired),
    do: assign(socket, makers: Map.update!(socket.assigns.makers, "hub", &%{&1 | paired: paired}))

  # A command of a page to the hub: only with keys of devices, and only
  # while the link to the hub is connected.
  defp hub_command(socket, cmd, keys) do
    keys = Enum.filter(keys, &key?/1)

    case socket.assigns.makers["hub"] do
      %{state: "connected"} = link when keys != [] or cmd == "scan" ->
        link = %{link | command: "pending", command_id: nil}
        makers = Map.put(socket.assigns.makers, "hub", link)

        {:halt,
         socket
         |> assign(makers: makers)
         |> LiveView.push_event("maker:hub_command", %{cmd: cmd, keys: keys})}

      _link ->
        {:halt, socket}
    end
  end

  defp key?(key), do: is_binary(key) and key =~ ~r/\A[A-Za-z0-9_-]{1,64}\z/

  @doc """
  The state of a hub from the hook, or `:error`: its version and the state
  of the last command (`id`, `cmd`, `state`, `error` and its `devices`).
  """
  def read_hub(%{} = hub) do
    setup = hub["setup"]

    %{
      version: text(hub["version"]),
      setup: if(is_map(setup), do: read_setup(setup)),
      rules: HubRules.read(hub["rules"]),
      rule_states: HubRules.read_states(hub["rule_states"]),
      watch: read_watch(hub["watch"]),
      scan: read_scan(hub["scan"])
    }
  end

  def read_hub(_hub), do: :error

  # The last scan of the network of the router (tools/diy-hub/scan.go):
  # the devices, and the time in the words of the page (`when`).
  @max_scan 40

  defp read_scan(%{} = scan) do
    %{
      when: text(scan["when"]),
      devices:
        for %{"key" => key} = device <- Enum.take(list(scan["devices"]), @max_scan), key?(key) do
          %{
            key: key,
            mac: text(device["mac"]),
            ip: text(device["ip"]),
            host: text(device["host"]),
            wifi: device["wifi"] == true,
            signal: if(is_number(device["signal"]), do: round(device["signal"])),
            maker: if(device["maker"] == "pecron", do: "pecron"),
            device_key: if(key?(device["device_key"]), do: device["device_key"]),
            name: text(device["name"]),
            model: text(device["model"]),
            linked: device["linked"] == true,
            watched: device["watched"] == true
          }
        end
    }
  end

  defp read_scan(_scan), do: nil

  # The watches of a hub (tools/diy-hub/watch.go): what the router sees of
  # each device. The page gives each time in the words of its time zone
  # (`when`).
  @max_watch 8
  @max_watch_links 12
  @max_watch_events 30
  @max_watch_kept 20

  defp read_watch(list) when is_list(list) do
    for %{"key" => key} = watch <- Enum.take(list, @max_watch), key?(key) do
      last = map(watch["last"])
      capture = map(watch["capture"])

      %{
        key: key,
        name: text(watch["name"]),
        model: text(watch["model"]),
        mac: text(watch["mac"]),
        when: text(watch["when"]),
        ip: text(last["ip"]),
        wifi: read_wifi(last["wifi"]),
        sources: read_sources(map(last["sources"])),
        links:
          for(
            %{} = link <- Enum.take(list(last["links"]), @max_watch_links),
            do: %{
              proto: text(link["proto"]),
              remote: text(link["remote"]),
              port: if(is_integer(link["port"]), do: link["port"]),
              state: text(link["state"]),
              quiet: link["quiet"] == true
            }
          ),
        events:
          for(
            %{"text" => text} = event <- Enum.take(list(watch["events"]), -@max_watch_events),
            text(text),
            do: %{text: text, when: text(event["when"])}
          )
          |> Enum.reverse(),
        kept:
          for(
            %{"why" => why} = kept <- Enum.take(list(watch["kept"]), -@max_watch_kept),
            text(why),
            do: %{
              why: why,
              when: text(kept["when"]),
              files: if(is_integer(kept["files"]), do: kept["files"], else: 0)
            }
          )
          |> Enum.reverse(),
        capture: %{
          on: capture["on"] == true,
          packets: if(is_integer(capture["packets"]), do: capture["packets"], else: 0),
          error: text(capture["error"])
        }
      }
    end
  end

  defp read_watch(_list), do: []

  defp read_wifi(%{} = wifi) do
    %{
      connected: wifi["connected"] == true,
      iface: text(wifi["iface"]),
      signal: if(is_number(wifi["signal"]), do: round(wifi["signal"])),
      rate: text(wifi["rx_rate"])
    }
  end

  defp read_wifi(_wifi), do: nil

  defp read_sources(sources) do
    %{wifi: text(sources["wifi"]), links: text(sources["links"]), log: text(sources["log"])}
  end

  defp map(%{} = value), do: value
  defp map(_value), do: %{}

  defp list(value) when is_list(value), do: value
  defp list(_value), do: []

  defp read_setup(setup) do
    devices = if is_list(setup["devices"]), do: setup["devices"], else: []

    %{
      id: if(key?(setup["id"]), do: setup["id"]),
      cmd:
        if(setup["cmd"] in ~w(sign_in link unlink new_key rules watch unwatch scan),
          do: setup["cmd"]
        ),
      state: if(setup["state"] in ~w(working done failed), do: setup["state"]),
      error: text(setup["error"]),
      devices:
        for(
          %{"key" => key} = device <- Enum.take(devices, @max_stations),
          key?(key),
          do: %{
            key: key,
            name: text(device["name"]),
            model: text(device["model"]),
            ok: device["ok"] == true,
            note: text(device["note"]),
            linked: device["linked"] == true,
            watched: device["watched"] == true
          }
        )
    }
  end

  @doc """
  Tells if the last command of the page waits for the hub: it goes to the
  relay, or the hub has not told its end (its state has no setup with the
  id of the command, or the hub still works on it).
  """
  def waiting?(%{command: command} = link) when command in ~w(pending sent) do
    case link.hub && link.hub.setup do
      %{id: id, state: state} when id != nil and id == link.command_id -> state == "working"
      _setup -> true
    end
  end

  def waiting?(_link), do: false

  @doc "The text of the last command of a page to a hub."
  def command_text("pending"), do: "The app sends it to the hub."
  def command_text("sent"), do: "The hub gets it in the next half minute."
  def command_text(error), do: message(error, "hub")

  @doc "The state of the last command, as the hub tells it, in words."
  def setup_text(%{state: "working", cmd: "sign_in"}),
    do: "The hub signs in to your account."

  def setup_text(%{state: "working", cmd: "new_key"}),
    do: "The hub asks Pecron for a new key."

  def setup_text(%{state: "working"}), do: "The hub does it now."
  def setup_text(%{state: "failed", error: error}), do: error || "The hub did not do it."
  def setup_text(%{state: "done", cmd: "rules"}), do: "The hub runs the new rules."

  def setup_text(%{state: "done", cmd: "sign_in", devices: []}), do: "The account has no devices."

  def setup_text(%{state: "done", cmd: "sign_in"}),
    do: "The hub found these devices. Select the ones to link to the hub."

  def setup_text(%{state: "done", cmd: "watch"}),
    do: "The hub watches the device from the router now."

  def setup_text(%{state: "done", cmd: "unwatch"}), do: "The hub stopped the watch."

  def setup_text(%{state: "done", cmd: "scan"}),
    do: "The hub looked at the devices on its network. The screen of the hub shows them."

  def setup_text(%{state: "done", cmd: "new_key"}),
    do: "Pecron made a new key. Select the station to link it to the hub."

  def setup_text(%{state: "done"}), do: "Done. The hub reads its devices now."
  def setup_text(_setup), do: nil

  @doc "The text of an ask for an update of a hub: waits, asked, or an error."
  def update_text("pending"), do: "The app asks the hub to update."

  def update_text("asked"),
    do:
      "The hub looks for a new version in the next minute. If there is one, it installs it and starts again."

  def update_text(error), do: message(error, "hub")

  # The switches of a station of a new list: the parts with a state. A
  # station that the maker cannot reach, with no state of a switch, keeps
  # the switches of the last list. With no last list, the page does not
  # know them (`nil`): so it tells no false "no switch".
  defp station_switches(station, known) do
    parts = Enum.filter(@switch_parts, &station[&1])
    if parts == [] and not station["online"], do: known[station["id"]], else: parts
  end

  defp regions, do: Enum.map(@regions, &elem(&1, 0))

  @doc """
  The stations from the hook: `nil`, a list of stations, or `:error`. A
  station with an id that the page cannot read makes the payload an
  error. Else the page tells that the account does not have the station.
  A number that the page cannot read is `nil`, so one number does not
  stop the other stations. A battery is from 0 to 100 %, and a power from
  0 to 1,000,000 W. A name or a model that is too long is `nil`, and so is
  a switch with a state that the page does not know.
  """
  def read_stations(nil), do: nil

  def read_stations(stations) when is_list(stations) and length(stations) <= @max_stations do
    read = Enum.map(stations, &read_station/1)
    if Enum.any?(read, &is_nil/1), do: :error, else: read
  end

  def read_stations(_stations), do: :error

  defp read_station(%{"id" => id} = station) do
    parts = @numbers ++ Enum.map(@details, &elem(&1, 0))
    numbers = Map.new(parts, &{&1, number(&1, station[&1])})
    switches = Map.new(@switch_parts, &{&1, if(station[&1] in ~w(on off), do: station[&1])})
    charge = station["charge"]
    charge = if is_number(charge) and charge >= 0 and charge <= 100, do: charge

    if Pecron.id?(id) do
      numbers
      |> Map.merge(switches)
      |> Map.put("charge", charge)
      |> Map.merge(%{
        "id" => id,
        "name" => text(station["name"]),
        "model" => text(station["model"]),
        "problem" => text(station["problem"]),
        "online" => station["online"] == true
      })
    end
  end

  defp read_station(_station), do: nil

  defp number("battery", value) when is_number(value) and value >= 0 and value <= 100, do: value
  defp number("battery", _value), do: nil
  defp number(_part, value) when is_number(value) and value >= 0 and value <= 1_000_000, do: value
  defp number(_part, _value), do: nil

  # The text of a number of the panel: a voltage with one decimal, a power
  # in watts.
  defp detail("volts", value), do: :erlang.float_to_binary(value / 1, decimals: 1) <> " V"
  defp detail(_part, value), do: Format.int(value) <> " W"

  # An empty name is no name: the page then tells the maker or the model.
  defp text(value) when is_binary(value) and byte_size(value) <= @max_text,
    do: if(String.trim(value) == "", do: nil, else: value)

  defp text(_value), do: nil

  @doc "The state of the link to a maker, in words."
  def status(%{state: "loading"}, _maker), do: nil
  def status(%{state: "none"}, _maker), do: "Not connected."
  def status(%{state: "connecting"}, maker), do: "The app connects to #{name(maker)}."

  def status(%{state: "connected", stations: stations}, maker),
    do: "Connected to #{name(maker)}: #{Format.count(length(stations || []), "station")}."

  def status(%{state: "offline", error: "crypto"}, maker),
    do: "The app cannot connect to #{name(maker)} in this browser."

  def status(%{state: "offline"}, "hub"),
    do: "The app has no new state of the home hub now. It tries again in 5 seconds."

  def status(%{state: "offline"}, maker),
    do: "The app cannot reach #{name(maker)} now. It tries again in 30 seconds."

  def status(%{state: "refused"}, "pecron"),
    do: "Pecron does not accept the token. Make a new token and connect again."

  def status(%{state: "refused"}, "hub"),
    do:
      "The pairing code does not open the state of the hub. Open the pairing link of the hub again."

  def status(%{state: "refused"}, "ecoflow"),
    do:
      "EcoFlow does not accept the keys. Look at the region, the keys and the clock of this device, and connect again."

  @doc "Why the last step did not work, in words."
  def message("format", "pecron"), do: "A token of Pecron starts with phk_. Copy all of it."

  def message("format", "hub"),
    do:
      "A pairing code of a home hub starts with dh1_. Open the link on the page of the hub, or copy all of it."

  def message("format", "ecoflow"),
    do: "Put the access key and the secret key from the developer site of EcoFlow."

  def message("storage", maker),
    do: "This browser cannot keep the #{secret(maker)}. Look at the settings of the site."

  def message("token", maker), do: "#{name(maker)} does not accept the #{secret(maker)}."

  def message("denied", "pecron"),
    do:
      "Pecron did not let the app turn the outlets on or off. On app.pecron.com, look at the option \"Allow HA to send control commands\"."

  def message("denied", "ecoflow"), do: "EcoFlow did not accept the keys for this control."

  def message("unreachable", "hub"), do: "The home hub sent no state yet. Is it on?"
  def message("unreachable", maker), do: "#{name(maker)} does not answer now."
  def message("offline", _maker), do: "The app cannot reach its server. Look at the network."

  def message("timeout", _maker),
    do: "The app got no answer in 20 seconds. Look at the network, and try again later."

  def message("failed", maker), do: "#{name(maker)} did not do it. Try again."

  def message("crypto", "hub"),
    do:
      "This browser cannot open the state of the home hub. Open the app with an address that starts with https."

  def message("refused", _maker), do: "The station did not take the change."

  def message("unchanged", _maker),
    do:
      "The station did not change. It may not take changes over the home Wi-Fi: change it in the app of Pecron."

  def message("unknown", _maker),
    do: "The station did not tell its new state. Look at the station."

  def message("station", "hub"),
    do: "The home hub cannot reach the station now. Is it on the home Wi-Fi?"

  def message("station", maker), do: "#{name(maker)} cannot reach the station now."

  def message("crypto", maker),
    do:
      "This browser cannot sign the requests to #{name(maker)}. Open the app with an address that starts with https."

  # The token of Pecron, or the keys of EcoFlow.
  defp secret("pecron"), do: "token"
  defp secret("ecoflow"), do: "keys"
  defp secret("hub"), do: "pairing code"

  @doc """
  The state of a switch of a station of a maker (`station/2`), in words. A
  part that the station does not have gets the same words, also with no
  link.
  """
  def switch_text(%{state: "none"}, maker), do: "#{name(maker)} has no switch for it."

  def switch_text(%{online: false}, maker),
    do: "The app has no link to #{name(maker)} now."

  def switch_text(%{pending: true}, maker), do: "#{name(maker)} turns it on."
  def switch_text(%{pending: false}, maker), do: "#{name(maker)} turns it off."

  def switch_text(switch, maker) do
    error = switch.error && message(switch.error, maker)

    state =
      case switch.state do
        "on" -> "It is on."
        "off" -> "It is off."
        "unavailable" -> "#{name(maker)} cannot reach the station now."
        nil -> "The app waits for its state."
      end

    Enum.join(List.wrap(error) ++ [state], " ")
  end

  attr :makers, :map, required: true
  attr :maker, :string, required: true
  attr :title, :boolean, default: true, doc: "the name of the maker on the card"

  @doc """
  The card of the direct link to a maker, in Settings. It has the state of
  the link, and the key Connect or the key Disconnect. For Pecron, the
  form has the field of the token. For EcoFlow, it has the fields of the
  region and of the two keys.
  """
  def card(assigns) do
    assigns = assign(assigns, link: assigns.makers[assigns.maker], name: name(assigns.maker))

    ~H"""
    <div id={"#{@maker}-card"} lang="en" class="space-y-2">
      <h2 :if={@title} class="text-lg font-bold">{@name}</h2>
      <.intro maker={@maker} name={@name} />
      <%!-- The status takes the focus after Connect and Disconnect: the
        form or the key goes. --%>
      <p id={"#{@maker}-status"} role="status" class="text-sm font-medium" tabindex="-1">
        {status(@link, @maker)}
      </p>
      <%!-- The key Disconnect comes before the error and the form: an
        element that comes above a key makes the key lose the focus. --%>
      <button
        :if={@link.state in ~w(connecting connected offline refused)}
        type="button"
        id={"#{@maker}-disconnect"}
        phx-click={JS.push("maker_disconnect") |> JS.dispatch("diy:focus", to: "##{@maker}-status")}
        phx-value-maker={@maker}
        class="btn btn-sm"
      >
        Disconnect
      </button>
      <%!-- A home hub updates itself from a release of the app, once in a day
        and when the person asks. --%>
      <div :if={@maker == "hub" and @link.state == "connected"} class="space-y-1">
        <button
          type="button"
          id="hub-update"
          phx-click="maker_update"
          phx-value-maker="hub"
          disabled={@link.update == "pending"}
          class="btn btn-sm"
        >
          Update the hub
        </button>
        <p :if={@link.update} id="hub-update-status" role="status" class="text-sm">
          {update_text(@link.update)}
        </p>
        <p :if={@link.hub && @link.hub.version} id="hub-version" class="text-xs opacity-70">
          The hub runs version {@link.hub.version}.
        </p>
      </div>
      <%!-- The app gives the hub its devices: the hub signs in to the account
        of a maker one time, and the person links the devices that it finds. --%>
      <.hub_devices :if={@maker == "hub" and @link.state == "connected"} link={@link} />
      <.hub_watch :if={@maker == "hub" and watching?(@link)} watch={@link.hub.watch} />
      <p
        :if={@link.error && @link.error != "token"}
        id={"#{@maker}-error"}
        role="alert"
        class="text-sm text-error"
      >
        {message(@link.error, @maker)}
      </p>
      <form
        :if={@link.state in ~w(none refused)}
        id={"#{@maker}-form"}
        data-maker={@maker}
        phx-submit={JS.dispatch("maker:connect") |> JS.dispatch("diy:focus", to: "##{@maker}-status")}
        class="flex flex-wrap gap-2 items-end"
      >
        <.fields maker={@maker} name={@name} region={@link.region} />
        <button class="btn btn-sm">Connect</button>
      </form>
      <p :if={@link.state in ~w(none refused)} class="text-xs opacity-70">
        <.help maker={@maker} />
      </p>
    </div>
    """
  end

  attr :watch, :list, required: true

  # The watches of a hub: what the router sees of each device, and the
  # changes that it saw. The full records are on the page of the hub at
  # home.
  defp hub_watch(assigns) do
    ~H"""
    <div id="hub-watch" class="space-y-3 pt-2">
      <h3 class="text-base font-bold">Watch from the router</h3>
      <p class="text-sm">
        The hub looks at these devices from the router each 30 seconds, and never connects to them. The router keeps about 10 days of records and of their packets, and a copy of each odd moment. Open the page of the hub at home to download them.
      </p>
      <div :for={w <- @watch} id={"hub-watch-#{w.key}"} class="space-y-1 text-sm">
        <p class="font-medium">{watch_name(w)}</p>
        <p :if={w.when} class="text-xs opacity-70">Last look: {w.when}</p>
        <p id={"hub-watch-wifi-#{w.key}"}>{wifi_text(w)}</p>
        <p>Address: {w.ip || "none"}</p>
        <p :if={w.links == []}>No connections through the router.</p>
        <ul :if={w.links != []} id={"hub-watch-links-#{w.key}"} class="list-disc pl-5">
          <li :for={link <- w.links}>{link_text(link)}</li>
        </ul>
        <p id={"hub-watch-capture-#{w.key}"}>{capture_text(w.capture)}</p>
        <p :if={w.kept == []} id={"hub-watch-kept-#{w.key}"}>No odd moment yet.</p>
        <div :if={w.kept != []} id={"hub-watch-kept-#{w.key}"}>
          <p>Odd moments that the router keeps:</p>
          <ul class="list-disc pl-5">
            <li :for={kept <- w.kept}>{kept_text(kept)}</li>
          </ul>
        </div>
        <details :if={w.events != []}>
          <summary>Changes ({length(w.events)})</summary>
          <ul id={"hub-watch-events-#{w.key}"} class="list-disc pl-5 text-xs">
            <li :for={event <- w.events}>{event_text(event)}</li>
          </ul>
        </details>
      </div>
    </div>
    """
  end

  # The Wi-Fi of a watched device, in words.
  defp wifi_text(%{wifi: %{connected: true} = wifi}) do
    "On the Wi-Fi" <>
      if(wifi.iface, do: " (#{wifi.iface})", else: "") <>
      if(wifi.signal, do: ", signal #{wifi.signal} dBm", else: "") <>
      if(wifi.rate, do: ", #{wifi.rate}", else: "") <> "."
  end

  defp wifi_text(%{wifi: %{connected: false}}), do: "Not on the Wi-Fi of the router."
  defp wifi_text(_watch), do: "The router does not tell the Wi-Fi of its devices."

  defp capture_text(%{error: error}) when is_binary(error), do: error

  defp capture_text(%{on: true, packets: packets}),
    do: "The capture keeps its packets: #{packets} so far."

  defp capture_text(%{packets: packets}), do: "The capture is off. It kept #{packets} packets."

  defp watching?(%{state: "connected", hub: %{watch: [_ | _]}}), do: true
  defp watching?(_link), do: false

  defp watch_name(watch),
    do:
      (watch.name || watch.mac || watch.key) <> if(watch.model, do: " (#{watch.model})", else: "")

  defp link_text(link) do
    "#{link.proto} #{link.remote}:#{link.port}" <>
      if(link.state, do: ", #{link.state}", else: "") <> if(link.quiet, do: ", no data", else: "")
  end

  defp kept_text(kept),
    do: "#{if kept.when, do: kept.when <> ": "}#{kept.why} (#{kept.files} files)"

  defp event_text(%{when: nil, text: text}), do: text
  defp event_text(event), do: "#{event.when}: #{event.text}"

  attr :link, :map, required: true

  # The devices of a hub: the sign-in to the account of a maker, and the
  # devices of the last sign-in, to link or to unlink. The password goes to
  # the hook (JS.dispatch), never to the LiveView: the hook seals it for
  # the hub.
  defp hub_devices(assigns) do
    link = assigns.link
    setup = link.hub && link.hub.setup
    waiting = waiting?(link)
    # The setup of the command that waits, and a setup of a command before
    # it, which the card does not show while it waits.
    mine = setup && setup.id != nil && setup.id == link.command_id
    # The end that the hub told, when the card waits for no command.
    shown = not waiting and (mine || link.command not in ~w(pending sent))

    assigns =
      assign(assigns,
        setup: setup,
        waiting: waiting,
        progress: if(waiting, do: (mine && setup_text(setup)) || command_text(link.command)),
        result: if(setup && shown, do: setup_text(setup))
      )

    ~H"""
    <div id="hub-devices" class="space-y-2 pt-2">
      <h3 class="text-base font-bold">Add devices from an account</h3>
      <p class="text-sm">
        The hub signs in to your Pecron account one time, to get the key of each station. Your password goes to the hub sealed: the server of the app cannot read it. The hub keeps the keys, not your password.
      </p>
      <form
        id="hub-sign-in"
        phx-submit={JS.dispatch("maker:hub_sign_in")}
        class="flex flex-wrap gap-2 items-end"
      >
        <input type="hidden" name="maker" value="pecron" />
        <label>
          <span class="text-sm">Where you made the Pecron account</span>
          <select name="region" class="select select-sm block">
            <option value="na">North America</option>
            <option value="eu">Europe</option>
          </select>
        </label>
        <label>
          <span class="text-sm">Email</span>
          <input
            name="email"
            type="email"
            autocomplete="username"
            class="input input-sm w-64 max-w-full block"
          />
        </label>
        <label>
          <span class="text-sm">Password</span>
          <input
            name="password"
            type="password"
            autocomplete="current-password"
            class="input input-sm w-64 max-w-full block"
          />
        </label>
        <button class="btn btn-sm" disabled={@waiting}>Find devices</button>
      </form>
      <%!-- While the hub works on a command, the card shows that it works,
        and the keys wait. --%>
      <p :if={@progress} id="hub-command" role="status" class="text-sm flex gap-2 items-center">
        <span class="loading loading-spinner loading-xs" aria-hidden="true"></span>
        {@progress}
      </p>
      <p
        :if={@link.command && not @waiting && @link.command not in ~w(pending sent)}
        id="hub-command"
        role="status"
        class="text-sm"
      >
        {command_text(@link.command)}
      </p>
      <p :if={@result} id="hub-setup" role="status" class="text-sm">
        {@result}
      </p>
      <form
        :if={@setup && @setup.devices != []}
        id="hub-link"
        phx-submit="maker_hub_link"
        class="space-y-1"
      >
        <p
          :if={Enum.any?(@setup.devices, &(not &1.ok and not &1.linked))}
          id="hub-new-key-help"
          class="text-xs opacity-70"
        >
          When Pecron gives no key for a station, "Make a new key" asks Pecron for a new one. The old key of the station stops.
        </p>
        <div :for={device <- @setup.devices} class="flex flex-wrap gap-2 items-center text-sm">
          <label class="flex gap-2 items-center">
            <input
              type="checkbox"
              name="keys[]"
              value={device.key}
              disabled={not device.ok or device.linked}
              checked={device.linked}
              class="checkbox checkbox-sm"
            />
            <span>{device_label(device)}</span>
          </label>
          <button
            :if={not device.ok and not device.linked}
            type="button"
            id={"hub-new-key-#{device.key}"}
            phx-click="maker_hub_new_key"
            phx-value-key={device.key}
            disabled={@waiting}
            data-confirm="Pecron makes a new key for this station, and its old key stops. Make a new key?"
            class="btn btn-xs"
          >
            Make a new key
          </button>
          <button
            :if={device.linked}
            type="button"
            id={"hub-unlink-#{device.key}"}
            phx-click="maker_hub_unlink"
            phx-value-key={device.key}
            class="btn btn-xs"
          >
            Unlink
          </button>
          <button
            type="button"
            id={"hub-watch-button-#{device.key}"}
            phx-click={if(device.watched, do: "maker_hub_unwatch", else: "maker_hub_watch")}
            phx-value-key={device.key}
            disabled={@waiting}
            class="btn btn-xs"
          >
            {if device.watched, do: "Stop the watch", else: "Watch"}
          </button>
        </div>
        <button class="btn btn-sm" disabled={@waiting}>Link to the hub</button>
      </form>
    </div>
    """
  end

  # A device of the last sign-in: its name and model, and why the hub has
  # no key of it, or that the hub reads it.
  defp device_label(device) do
    name = "#{device.name || device.key} (#{device.model || "unknown model"})"

    cond do
      device.linked -> name <> ": linked to the hub"
      not device.ok -> name <> ": " <> (device.note || "the hub has no key of it")
      true -> name
    end
  end

  attr :maker, :string, required: true
  attr :name, :string, required: true

  # What the link gives, and where the token or the keys go.
  defp intro(%{maker: "pecron"} = assigns) do
    ~H"""
    <p class="text-sm">
      See your {@name} stations from anywhere, with no Home Assistant, and turn their outlets on and off.
      The token stays on this device. Each request goes through the server of the app, which keeps no token.
    </p>
    <p class="text-sm">
      The token has the same access as your account: it reads your stations and turns their outlets on and off.
      On the portal, the options "Exposed devices" and "Allow HA to send control commands" choose the stations that the app sees, and the controls that it can send.
    </p>
    """
  end

  defp intro(%{maker: "hub"} = assigns) do
    ~H"""
    <p class="text-sm">
      See the devices of your home hub from anywhere. The hub runs at home (for example on your router), reads your stations on your home network, and sends their state to the app, sealed. The app sets up the hub: after the pairing, add the devices of your accounts here.
    </p>
    <p class="text-sm">
      The pairing code is the key of the seal. It stays on this device: the server of the app passes the sealed state, cannot read it, and does not keep it.
    </p>
    """
  end

  defp intro(%{maker: "ecoflow"} = assigns) do
    ~H"""
    <p class="text-sm">
      See your {@name} stations from anywhere, with no Home Assistant, and turn their outlets on and off.
      The keys stay on this device. This page calls EcoFlow directly: the server of the app never sees the keys.
    </p>
    <p class="text-sm">
      The keys have the same access as your account: they read your stations and turn their outlets on and off.
      The app knows the DELTA Pro, the DELTA Pro 3 and the DELTA Pro Ultra.
    </p>
    """
  end

  attr :maker, :string, required: true
  attr :name, :string, required: true
  attr :region, :string, default: nil

  # The fields of the form: the token of Pecron, or the region and the two
  # keys of EcoFlow. The hook reads them; the LiveView never gets the keys.
  defp fields(%{maker: "pecron"} = assigns) do
    ~H"""
    <label>
      <span class="text-sm">Your token of {@name}</span>
      <input
        name="token"
        type="password"
        autocomplete="off"
        spellcheck="false"
        placeholder="phk_…"
        class="input input-sm w-72 max-w-full block"
      />
    </label>
    """
  end

  defp fields(%{maker: "hub"} = assigns) do
    ~H"""
    <label>
      <span class="text-sm">The pairing code of your hub</span>
      <input
        name="token"
        type="password"
        autocomplete="off"
        spellcheck="false"
        placeholder="dh1_…"
        class="input input-sm w-72 max-w-full block"
      />
    </label>
    """
  end

  defp fields(%{maker: "ecoflow"} = assigns) do
    ~H"""
    <label>
      <span class="text-sm">The region of your account</span>
      <%!-- The region of the last keys, when the form comes again. A patch
        does not change the choice of the person (phx-update="ignore"). --%>
      <select
        id="ecoflow-region"
        name="region"
        phx-update="ignore"
        class="select select-sm w-72 max-w-full block"
      >
        <option
          :for={{value, label} <- regions_with_names()}
          value={value}
          selected={value == @region}
        >
          {label}
        </option>
      </select>
    </label>
    <label>
      <span class="text-sm">Access key</span>
      <input
        name="access_key"
        type="password"
        autocomplete="off"
        spellcheck="false"
        class="input input-sm w-72 max-w-full block"
      />
    </label>
    <label>
      <span class="text-sm">Secret key</span>
      <input
        name="secret_key"
        type="password"
        autocomplete="off"
        spellcheck="false"
        class="input input-sm w-72 max-w-full block"
      />
    </label>
    """
  end

  attr :maker, :string, required: true

  # Where the person makes the token or the keys.
  defp help(%{maker: "pecron"} = assigns) do
    ~H"""
    Make the token on app.pecron.com: sign in with the account of the Pecron app, then make a long-lived token. You can stop the token there at any time.
    """
  end

  defp help(%{maker: "hub"} = assigns) do
    ~H"""
    On your phone, open the page of the hub on your home network, and tap "Open DIY". Or copy the link from that page.
    """
  end

  defp help(%{maker: "ecoflow"} = assigns) do
    ~H"""
    Make the keys on the developer site of EcoFlow (developer.ecoflow.com, or developer-eu.ecoflow.com in Europe): sign in with the account of the EcoFlow app, ask for access as a developer, then make the access key and the secret key. Select the region of your account. If EcoFlow does not accept the keys, try the other region.
    """
  end

  defp regions_with_names, do: @regions
end
