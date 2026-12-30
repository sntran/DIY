defmodule DIYWeb.Settings do
  @moduledoc """
  The settings of a build: the place, the utility area, the price of one
  kWh and the numbers of the house. The page also has the links to the
  clouds of the makers, and the file of the build (to keep it or to move
  it).

  The hubs (a Home Assistant hub, a DIY home hub) are not here: each one is
  an item in a room, and its panel on the stage sets it up
  (`DIYWeb.Inside`). This page only lists them, with a link to each.
  """
  use DIYWeb, :html

  alias DIY.{Build, House, Zip}
  alias DIY.Catalog
  alias DIYWeb.{Format, MakerLink}

  attr :locale, :string, default: "en", doc: "the language of the page"
  attr :build, :map, required: true
  attr :price, :map, required: true
  attr :market, :map, required: true
  attr :uploads, :map, required: true
  attr :ha, :map, required: true, doc: "the link to Home Assistant (`DIYWeb.HomeAssistant`)"
  attr :makers, :map, default: %{}, doc: "the direct links to the makers (`DIYWeb.MakerLink`)"
  attr :saved, :string, default: nil, doc: "the stamp of the stored build (`DIYWeb.Device`)"
  attr :zip_error, :string, default: nil, doc: "the error of the last ZIP code"
  attr :zip_text, :string, default: nil, doc: "the text that the person typed, after an error"

  # The kinds of the hubs.
  @hubs ~w(home_assistant home_hub)

  # The hubs of the build, each with its room, in the order of the items.
  defp hubs(build) do
    for %{type: type} = item <- build.items,
        type in @hubs,
        {:ok, room} <- [Build.room(build, item.room)],
        do: %{item: item, room: room}
  end

  def settings(assigns) do
    {:ok, place} = Zip.lookup(assigns.build.zip)
    assigns = assign(assigns, :place, place)

    ~H"""
    <section id="settings" class="space-y-6">
      <h1 class="text-2xl font-bold">{gettext("Settings")}</h1>

      <DIYWeb.Start.languages locale={@locale} return="/settings" title />

      <div class="space-y-2">
        <h2 class="text-lg font-bold">{gettext("The place")}</h2>
        <form id="settings-zip" phx-submit="zip" class="flex gap-2 items-end">
          <label>
            <span class="text-sm">{gettext("ZIP code")}</span>
            <input
              name="zip"
              value={@zip_text || @build.zip}
              inputmode="numeric"
              maxlength="5"
              aria-invalid={@zip_error && "true"}
              aria-describedby={@zip_error && "settings-zip-error"}
              class={["input input-sm w-28 block", @zip_error && "input-error"]}
            />
          </label>
          <button class="btn btn-sm">{gettext("Change")}</button>
        </form>
        <p :if={@zip_error} id="settings-zip-error" role="alert" class="text-sm text-error">
          {@zip_error}
        </p>
        <p class="text-sm opacity-80">{Zip.state_name(@place.state)}</p>

        <div :if={@place.state == "TX"} id="utility" class="space-y-1 text-sm">
          <p :if={@build.market && @build.market.choice}>
            {if @build.market.utility,
              do:
                gettext("Retail choice: %{utility} delivers the power.",
                  utility: @build.market.utility
                ),
              else: gettext("Retail choice.")}
          </p>
          <p :if={@build.market && not @build.market.choice}>
            {gettext("No retail choice: a city utility or a co-op sells the power.")}
          </p>
          <div class="flex flex-wrap gap-2">
            <button type="button" phx-click="utility" phx-value-choice="false" class="btn btn-xs">
              {gettext("My utility is a city utility or a co-op")}
            </button>
            <button type="button" phx-click="utility" phx-value-choice="true" class="btn btn-xs">
              {gettext("I choose my retail plan")}
            </button>
          </div>
        </div>
      </div>

      <div class="space-y-2">
        <h2 class="text-lg font-bold">{gettext("The price of power")}</h2>
        <p class="text-sm">
          {gettext("Now: %{price} for each kWh, %{source}.",
            price: Format.cents(@price.cents),
            source: DIY.Gettext.t(@price.source)
          )}
        </p>
        <form id="settings-price" phx-submit="price" class="flex gap-2 items-end">
          <label>
            <span class="text-sm">
              {gettext(
                "Your price, in cents for one kWh (the total of the bill ÷ the kWh of the bill)"
              )}
            </span>
            <input
              name="price"
              value={@build.price && Format.value(Float.round(@build.price, 2))}
              inputmode="decimal"
              placeholder="14.5"
              class="input input-sm w-28 block"
            />
          </label>
          <button class="btn btn-sm">{gettext("Save")}</button>
        </form>
        <p class="text-xs opacity-70">
          {gettext(
            "Leave it empty to use the typical price. Then the app also forgets the kWh of your bill."
          )}
        </p>
        <form id="settings-night" phx-submit="power" class="space-y-2">
          <p class="text-sm">
            {gettext(
              "A plan with a different price at night (for example, free nights): the price and the hours of the night."
            )}
          </p>
          <div class="flex flex-wrap gap-2 items-end">
            <label>
              <span class="text-sm">{gettext("At night (cents)")}</span>
              <input
                name="night_cents"
                value={@build.power.night_cents && Format.value(@build.power.night_cents)}
                inputmode="decimal"
                placeholder={gettext("none")}
                class="input input-sm w-24 block"
              />
            </label>
            <label>
              <span class="text-sm">{gettext("From (hour)")}</span>
              <input
                name="night_from"
                value={@build.power.night_from}
                inputmode="numeric"
                class="input input-sm w-20 block"
              />
            </label>
            <label>
              <span class="text-sm">{gettext("To (hour)")}</span>
              <input
                name="night_to"
                value={@build.power.night_to}
                inputmode="numeric"
                class="input input-sm w-20 block"
              />
            </label>
            <button class="btn btn-sm">{gettext("Save")}</button>
          </div>
          <p class="text-xs opacity-70">
            {gettext("Leave the price empty for one price at all hours.")}
          </p>
        </form>
      </div>

      <div class="space-y-2">
        <h2 class="text-lg font-bold">{gettext("The house")}</h2>
        <form id="settings-house" phx-submit="house" class="grid grid-cols-2 gap-2">
          <label>
            <span class="text-sm">{gettext("Size (sq ft)")}</span>
            <input
              name="house[size]"
              value={@build.house.size}
              inputmode="numeric"
              class="input input-sm w-full"
            />
          </label>
          <label>
            <span class="text-sm">{gettext("Year built")}</span>
            <input
              name="house[year]"
              value={@build.house.year}
              inputmode="numeric"
              class="input input-sm w-full"
            />
          </label>
          <label>
            <span class="text-sm">{gettext("Floors")}</span>
            <select name="house[floors]" class="select select-sm w-full">
              <option :for={floors <- 1..3} value={floors} selected={floors == @build.house.floors}>
                {floors}
              </option>
            </select>
          </label>
          <label>
            <span class="text-sm">{gettext("Heat")}</span>
            <select name="house[heat]" class="select select-sm w-full">
              <option
                :for={{key, label, _text} <- House.heats()}
                value={key}
                selected={key == @build.house.heat}
              >
                {DIY.Gettext.t(label)}
              </option>
            </select>
          </label>
          <button class="btn btn-sm col-span-2">{gettext("Save the house")}</button>
        </form>
        <p class="text-xs opacity-70">
          {gettext("The heat here is for the preset only. The items of the rooms give the estimate.")}
        </p>
      </div>

      <div id="settings-hubs" lang="en" class="space-y-2">
        <h2 class="text-lg font-bold">Hubs</h2>
        <p class="text-sm">
          Your hubs are devices in your rooms. Open a hub to set it up and to connect it.
        </p>
        <ul :if={hubs(@build) != []} class="list-disc pl-5 text-sm">
          <li :for={hub <- hubs(@build)}>
            <.link
              id={"settings-hub-#{hub.item.id}"}
              patch={~p"/inside?#{[room: hub.room.id, item: hub.item.id]}"}
              class="link"
            >
              {Catalog.name(hub.item)}
            </.link>
            in {hub.room.name}{hub_state(hub.item.type, @ha, @makers)}
          </li>
        </ul>
        <p :if={hubs(@build) == []} id="settings-no-hub" class="text-sm">
          To add one, open a room, tap Item, and pick Home hub or Home Assistant hub.
        </p>
      </div>
      <MakerLink.card
        :for={maker <- Map.keys(@makers) -- ["hub"]}
        makers={@makers}
        maker={maker}
      />

      <div class="space-y-2">
        <h2 class="text-lg font-bold">{gettext("The file of your build")}</h2>
        <p class="text-sm">
          {gettext(
            "Your build stays on this device. Keep a file of it, or open it on a different device."
          )}
        </p>
        <a
          id="export"
          href={"data:application/json;charset=utf-8," <> Web.encode_uri_component(Build.export(@build))}
          download="small-steps-home.json"
          class="btn btn-sm"
        >
          {gettext("Keep a file of the build")}
        </a>
        <%!-- The hook shows this part when the device has a copy
        (assets/js/old_copy.js). --%>
        <div
          id="old-copy"
          phx-hook="OldCopy"
          phx-update="ignore"
          data-saved={@saved}
          class="space-y-2"
          hidden
        >
          <p class="text-sm">
            {gettext("This device has a copy of an old build that the app cannot read.")}
          </p>
          <a id="old-copy-file" download="small-steps-home-old.json" class="btn btn-sm">
            {gettext("Keep a file of the old copy")}
          </a>
        </div>
        <form id="import" phx-change="upload" phx-submit="upload">
          <label class="text-sm">
            {gettext("Open a file of a build")}
            <.live_file_input upload={@uploads.build_file} class="file-input file-input-sm block" />
          </label>
        </form>
      </div>

      <div class="space-y-2">
        <h2 class="text-lg font-bold">{gettext("Start again")}</h2>
        <button
          type="button"
          id="restart"
          phx-click="restart"
          data-confirm={gettext("Remove this build from this device and start again?")}
          class="btn btn-sm btn-error btn-outline"
        >
          {gettext("Start again")}
        </button>
      </div>
    </section>
    """
  end

  # The state of the link of a hub, in a few words.
  defp hub_state("home_assistant", %{state: "connected"}, _makers), do: ": connected."
  defp hub_state("home_hub", _ha, %{"hub" => %{state: "connected"}}), do: ": connected."
  defp hub_state(_type, _ha, _makers), do: "."
end
