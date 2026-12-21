defmodule DIYWeb.Share do
  @moduledoc """
  A shared house (docs/design.md, "A shared house"): the sheet of the
  share on the page House, and the page of a link (`/s/DATA`).
  """
  use DIYWeb, :html

  alias DIY.Share
  alias DIYWeb.{Format, Inside, Outside, SceneView}

  attr :share, :map,
    required: true,
    doc: """
    the link. It has `build`, `summary` (`DIY.Share.summary/3`), `zip`,
    `title`, `url`, `picture`, `data`, `save_data`, `inside` and `short`.
    `zip` is true when the link has the ZIP code. `inside` is true when
    the page of the link shows the rooms. `data` is the `DATA` of the long
    link. `save_data` is the `DATA` that Save to my account keeps: it
    always shows the rooms. `short` is true when `url` is a short link
    (`DIY.Links`). `url`, `picture`, `data` and `save_data` are `nil` for
    a house that is too large for a link
    """

  attr :short_error, :atom,
    default: nil,
    doc: "why the page could not make a short link: `:full`, `:many`, `:data` or `:storage`"

  attr :sky_pick, :map, required: true, doc: "the choice of the sky (`DIYWeb.Outside.sky_form/1`)"
  attr :sky_now, :map, default: nil, doc: "the sky at the house now (`DIY.Sky.now/3`)"

  attr :current_scope, :any,
    default: nil,
    doc: "the account of the person (`DIY.Accounts.Scope`), or nil"

  attr :saved, :atom,
    default: nil,
    doc: "the result of Save to my account for this link: `:saved`, `:many` or `:error`"

  @doc """
  The sheet of the share: what the link shows, the box of the ZIP code,
  the box of the rooms, the button Share (the hook Share, `assets/js/share.js`), and the button
  that saves the link in the account (`DIY.Accounts.save_house/2`).
  """
  def sheet(assigns) do
    ~H"""
    <Inside.sheet id="share-sheet" title={gettext("Share this house")} close={~p"/"}>
      <p :if={not @share.short} class="text-sm">
        {gettext(
          "The link shows your house and its numbers to a different person. The link carries the house: the app keeps no copy of it."
        )}
      </p>
      <p :if={@share.short} class="text-sm">
        {gettext("The link shows your house and its numbers to a different person.")}
      </p>
      <img
        :if={@share.picture}
        src={@share.picture}
        alt={@share.title}
        width="1200"
        height="630"
        class="w-full h-auto rounded-box border border-base-300"
      />
      <Outside.sky_form id="share-sky" pick={@sky_pick} now={@sky_now} />
      <ul class="text-sm list-disc ps-5 space-y-1">
        <li>{gettext("The house, its rooms and its items.")}</li>
        <li>
          {gettext("%{kwh} a year", kwh: Format.kwh(Share.year(@share.summary)))}{if @share.summary.cost,
            do: " · " <> gettext("%{cost} a year", cost: Format.money(@share.summary.cost))}
        </li>
        <li :if={@share.build.usage}>{gettext("The months of your meter.")}</li>
        <li :if={@share.zip}>{gettext("ZIP code %{zip}", zip: @share.build.zip)}</li>
        <li>
          {gettext(
            "Not in the link: your links to Home Assistant and to the makers of your stations."
          )}
        </li>
      </ul>
      <form id="share-zip" phx-change="share_zip">
        <label class="label cursor-pointer gap-2 text-sm whitespace-normal">
          <input type="hidden" name="zip" value="false" />
          <input
            type="checkbox"
            name="zip"
            value="true"
            checked={@share.zip}
            class="checkbox checkbox-sm"
          />
          {gettext("Put the ZIP code in the link. The weather and the plans need it.")}
        </label>
      </form>
      <form id="share-inside" phx-change="share_inside">
        <label class="label cursor-pointer gap-2 text-sm whitespace-normal">
          <input type="hidden" name="inside" value="false" />
          <input
            type="checkbox"
            name="inside"
            value="true"
            checked={@share.inside}
            class="checkbox checkbox-sm"
          />
          {gettext("Show the rooms of each floor on the page of the link.")}
        </label>
        <p :if={not @share.inside} id="share-outside-note" class="text-xs opacity-70 mt-1">
          {gettext(
            "The page then shows only the outside. The link still carries the rooms: a person sees them after Start from this house."
          )}
        </p>
      </form>
      <%= if @share.url do %>
        <label class="text-sm block">
          <span class="block font-semibold">{gettext("The link")}</span>
          <input
            id="share-link"
            type="text"
            readonly
            value={@share.url}
            class="input input-sm w-full"
          />
        </label>
        <button
          :if={not @share.short}
          id="share-short"
          type="button"
          phx-click="share_short"
          class="btn btn-sm w-full"
        >
          <.icon name="hero-link" class="size-4" /> {gettext("Make a short link")}
        </button>
        <p :if={not @share.short} class="text-xs opacity-70">
          {gettext(
            "A short link keeps a copy of the house on the server for one year after its last visit. The copy is locked with a key that only the link has."
          )}
        </p>
        <p :if={@share.short} id="share-short-note" class="text-xs opacity-70">
          {gettext(
            "This short link keeps a copy of the house on the server. The copy is locked with a key that only the link has. The link ends one year after its last visit."
          )}
        </p>
        <p :if={@short_error} id="share-short-error" role="alert" class="alert alert-warning text-sm">
          {gettext("The app cannot make a short link now. Share the long link.")}
        </p>
        <button
          id="share-button"
          type="button"
          phx-hook="Share"
          data-path={@share.url}
          data-title={@share.title}
          data-copied={gettext("The link is in the clipboard.")}
          data-failed={gettext("Copy the link from the box.")}
          data-status="share-status"
          class="btn btn-primary w-full"
        >
          <.icon name="hero-share" class="size-5" /> {gettext("Share")}
        </button>
        <%!-- Only the hook Share writes the status: a render of the page keeps it. --%>
        <p id="share-status" role="status" phx-update="ignore" class="text-sm min-h-5"></p>
        <div id="share-account" class="space-y-1">
          <button
            :if={@current_scope}
            id="share-save"
            type="button"
            phx-click="save_house"
            class="btn btn-sm w-full"
          >
            <.icon name="hero-bookmark" class="size-4" /> {gettext("Save to my account")}
          </button>
          <p :if={@saved == :saved} id="share-saved" role="status" class="text-sm">
            {gettext("The house is in your account.")}
            <a href={~p"/users/settings"} class="link">{gettext("Your account")}</a>
          </p>
          <p
            :if={@saved == :many}
            id="share-save-error"
            role="alert"
            class="alert alert-warning text-sm"
          >
            {gettext("Your account has 20 saved houses. Delete one, then try again.")}
          </p>
          <p
            :if={@saved == :error}
            id="share-save-error"
            role="alert"
            class="alert alert-warning text-sm"
          >
            {gettext("The app cannot save the house now. Try again later.")}
          </p>
          <p :if={!@current_scope} class="text-xs opacity-70">
            <a href={~p"/users/log-in"} class="link">{gettext("Sign in to save this house.")}</a>
            {gettext("Then you need no link to open it again.")}
          </p>
        </div>
      <% else %>
        <p id="share-too-large" role="alert" class="alert alert-warning text-sm">
          {gettext(
            "This house is too large for a link. A link can have 150 items and 50 rooms at most."
          )}
        </p>
      <% end %>
    </Inside.sheet>
    """
  end

  attr :shared, :any, required: true, doc: "`{:ok, shared}` or `{:error, reason}`"
  attr :build, :map, default: nil, doc: "the build of the device, or nil while it loads"
  attr :adopt, :atom, default: nil, doc: "`:confirm` when the button asks first"

  @doc """
  The page of the link of a shared house. It shows the house, the numbers
  of its year and a bar for each month. When the link shows the rooms,
  the page has the scene of the house (`DIYWeb.HouseScene`): a person
  looks at each floor from above and in 3D, and changes nothing. It has
  the button Start from this house.
  """
  def page(assigns) do
    ~H"""
    <section id="shared" class="space-y-4">
      <%= case @shared do %>
        <% {:ok, shared} -> %>
          <div>
            <h1 class="text-2xl font-bold">{gettext("A shared house")}</h1>
            <%!-- The title of the link is in its language: the page has the language of the person who opens it. --%>
            <p class="text-sm opacity-70">{DIYWeb.Picture.title(shared.build, shared.summary)}</p>
          </div>
          <div
            class="overflow-hidden rounded-box"
            role="img"
            aria-label={"#{shared.view.label}, on #{Outside.sky_label(shared.summary.sky)}"}
          >
            <Outside.house view={shared.view} sky={shared.summary.sky} />
          </div>
          <dl class="grid grid-cols-2 gap-3">
            <div class="rounded-box bg-base-200 p-3">
              <dt class="text-sm opacity-70">{gettext("Electricity in a year")}</dt>
              <dd id="shared-kwh" class="text-2xl font-bold">
                {Format.kwh(Share.year(shared.summary))}
              </dd>
            </div>
            <div :if={shared.summary.cost} class="rounded-box bg-base-200 p-3">
              <dt class="text-sm opacity-70">{gettext("Cost in a year")}</dt>
              <dd id="shared-cost" class="text-2xl font-bold">
                {Format.money(shared.summary.cost)}
              </dd>
            </div>
          </dl>
          <section :if={shared.scene} id="shared-inside" aria-labelledby="shared-inside-title">
            <h2 id="shared-inside-title" class="text-lg font-semibold">{gettext("Inside")}</h2>
            <p class="text-sm opacity-70 mb-2">
              {gettext("Tap a room or an item to see its name. Nothing changes.")}
            </p>
            <%!-- The scene is in English, as the page Rooms. --%>
            <div lang="en">
              <SceneView.scene
                id="shared-scene"
                facts={shared.scene}
                readonly
                class="h-[min(60dvh,520px)]"
              />
            </div>
          </section>
          <.bars months={shared.summary.months} />
          <p>
            {gettext(
              "Small Steps Home shows where the electricity of a house goes, and what a change can save. Start from this house, and then change it to your house."
            )}
          </p>
          <%= if @adopt == :confirm do %>
            <div
              id="adopt-confirm"
              role="alert"
              class="rounded-box border border-warning bg-warning/10 p-4 space-y-3"
            >
              <p>
                {gettext("This house takes the place of your house on this device.")}
                <.link navigate={~p"/settings"} class="link">
                  {gettext("Keep a file of your house first.")}
                </.link>
              </p>
              <div class="flex flex-wrap gap-2">
                <button
                  id="adopt-sure"
                  type="button"
                  phx-click="adopt"
                  phx-value-sure="true"
                  class="btn btn-sm btn-primary"
                >
                  {gettext("Start from this house")}
                </button>
                <button id="adopt-cancel" type="button" phx-click="adopt_cancel" class="btn btn-sm">
                  {gettext("Keep my house")}
                </button>
              </div>
            </div>
          <% else %>
            <button
              id="adopt"
              type="button"
              phx-click="adopt"
              disabled={is_nil(@build)}
              class="btn btn-primary btn-lg w-full"
            >
              {gettext("Start from this house")}
            </button>
          <% end %>
        <% {:error, :gone} -> %>
          <h1 class="text-2xl font-bold">{gettext("This link has no house")}</h1>
          <p id="shared-gone">
            {gettext(
              "This short link ended, or it is not complete. A short link ends one year after its last visit. Ask for the link again."
            )}
          </p>
          <.link navigate={~p"/"} id="shared-start" class="btn btn-primary">
            {gettext("Go to Small Steps Home")}
          </.link>
        <% {:error, :storage} -> %>
          <h1 class="text-2xl font-bold">{gettext("This link has no house")}</h1>
          <p id="shared-storage">
            {gettext("The app cannot open short links now. Try again later.")}
          </p>
          <.link navigate={~p"/"} id="shared-start" class="btn btn-primary">
            {gettext("Go to Small Steps Home")}
          </.link>
        <% {:error, _reason} -> %>
          <h1 class="text-2xl font-bold">{gettext("This link has no house")}</h1>
          <p>
            {gettext(
              "The link is not complete, or it is from a different version of the app. Ask for the link again."
            )}
          </p>
          <.link navigate={~p"/"} id="shared-start" class="btn btn-primary">
            {gettext("Go to Small Steps Home")}
          </.link>
      <% end %>
    </section>
    """
  end

  attr :months, :list, required: true

  # A bar for each month, from January.
  defp bars(assigns) do
    top = assigns.months |> Enum.max() |> max(1)

    assigns =
      assign(assigns,
        bars:
          Enum.zip([
            month_names(),
            DIYWeb.Picture.month_letters(),
            assigns.months,
            Enum.map(assigns.months, &(100 * &1 / top))
          ])
      )

    ~H"""
    <ol
      id="shared-months"
      class="flex h-32 items-end gap-0.5"
      aria-label={gettext("The kWh of each month")}
    >
      <li
        :for={{name, letter, kwh, height} <- @bars}
        class="flex-1 flex flex-col items-center h-full justify-end"
        aria-label={"#{name}: #{Format.kwh(kwh)}"}
      >
        <span class="w-full rounded-t-sm bg-primary/80" style={"height: #{Float.round(height, 1)}%"} />
        <span class="text-xs opacity-70" aria-hidden="true">{letter}</span>
      </li>
    </ol>
    """
  end

  defp month_names do
    [
      gettext("January"),
      gettext("February"),
      gettext("March"),
      gettext("April"),
      gettext("May"),
      gettext("June"),
      gettext("July"),
      gettext("August"),
      gettext("September"),
      gettext("October"),
      gettext("November"),
      gettext("December")
    ]
  end
end
