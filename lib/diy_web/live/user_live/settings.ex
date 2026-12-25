defmodule DIYWeb.UserLive.Settings do
  @moduledoc """
  The page of the account (`/users/settings`): the saved houses
  (`DIY.Accounts.list_houses/1`), and the button to sign out. After a
  recent sign-in (`DIY.Accounts.sudo_mode?/2`), it also changes the email
  address, and deletes the account. The link of the
  email to change the address comes back here
  (`/users/settings/confirm-email/TOKEN`).
  """
  use DIYWeb, :live_view

  require Logger

  alias DIY.Accounts
  alias DIY.Accounts.Limit
  alias DIYWeb.{AccountComponents, UserAuth}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <section id="account" class="space-y-6">
        <h1 class="text-2xl font-bold">{gettext("Your account")}</h1>
        <p class="text-sm">
          {gettext("You are signed in as %{email}.", email: @current_scope.user.email)}
        </p>

        <div id="saved-houses" class="space-y-2">
          <h2 class="text-lg font-bold">{gettext("Your saved houses")}</h2>
          <p :if={@houses == []} id="no-houses" class="text-sm">
            {gettext(
              "You have no saved houses. To save a house, open the page House, click Share this house, and then click Save to my account."
            )}
          </p>
          <ul :if={@houses != []} class="divide-y divide-base-300">
            <li :for={house <- @houses} id={"house-#{house.id}"} class="flex items-center gap-2 py-2">
              <div class="flex-1 min-w-0">
                <p class="truncate font-medium">{house.name}</p>
                <p class="text-xs opacity-70">
                  {gettext("Saved on %{date}",
                    date: Date.to_iso8601(DateTime.to_date(house.updated_at))
                  )}
                </p>
              </div>
              <a href={~p"/s/#{house.data}"} class="btn btn-xs">{gettext("Open")}</a>
              <button
                type="button"
                phx-click="delete_house"
                phx-value-id={house.id}
                data-confirm={gettext("Delete this saved house?")}
                class="btn btn-xs btn-ghost"
              >
                {gettext("Delete")}
              </button>
            </li>
          </ul>
        </div>

        <.link id="sign-out" href={~p"/users/log-out"} method="delete" class="btn btn-sm">
          {gettext("Sign out")}
        </.link>

        <p :if={!@sudo} id="sign-in-again" class="text-sm">
          {gettext("To change your email address, or to delete your account, sign in again.")}
          <.link navigate={~p"/users/log-in"} class="link">{gettext("Sign in again")}</.link>
        </p>

        <div :if={@sudo} class="space-y-6">
          <.form
            for={@email_form}
            id="email-form"
            phx-submit="update_email"
            phx-change="validate_email"
            class="space-y-2"
          >
            <h2 class="text-lg font-bold">{gettext("Your email address")}</h2>
            <AccountComponents.field
              field={@email_form[:email]}
              type="email"
              label={gettext("New email address")}
              autocomplete="username"
              required
            />
            <button class="btn btn-sm">{gettext("Change the email address")}</button>
          </.form>

          <div class="space-y-2">
            <h2 class="text-lg font-bold">{gettext("Delete your account")}</h2>
            <p class="text-xs opacity-70">
              {gettext("The app deletes your email address and your saved houses.")}
            </p>
            <.link
              id="delete-account"
              href={~p"/users/account"}
              method="delete"
              data-confirm={gettext("Delete your account and its saved houses?")}
              class="btn btn-sm btn-error btn-outline"
            >
              {gettext("Delete my account")}
            </.link>
          </div>
        </div>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Accounts.update_user_email(socket.assigns.current_scope.user, token) do
        {:ok, _user} ->
          put_flash(socket, :info, gettext("Your email address is changed."))

        {:error, _reason} ->
          put_flash(
            socket,
            :error,
            gettext("This link ended, or it is not correct. Ask for a new link.")
          )
      end

    {:ok, push_navigate(socket, to: ~p"/users/settings")}
  end

  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user

    {:ok,
     socket
     |> assign(:sudo, Accounts.sudo_mode?(user))
     |> assign(:houses, Accounts.list_houses(socket.assigns.current_scope))
     |> assign(
       :email_form,
       to_form(Accounts.change_user_email(user, %{}, validate_unique: false))
     )
     |> assign(:address, DIYWeb.Address.socket_key(socket))}
  end

  @impl true
  def handle_event("delete_house", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    with {id, ""} <- Integer.parse(id), do: Accounts.delete_house(scope, id)
    {:noreply, assign(socket, :houses, Accounts.list_houses(scope))}
  end

  def handle_event("validate_email", %{"user" => params}, socket) do
    form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_email(params, validate_unique: false)
      |> to_form(action: :validate)

    {:noreply, assign(socket, :email_form, form)}
  end

  # The answer is the same when a different account has the address: the
  # page does not tell who has an account. Only an address of no
  # confirmed account gets the email, and the link checks again that the
  # address is free. The time of
  # the sign-in is checked at each send: a page can stay open.
  def handle_event("update_email", %{"user" => params}, socket) do
    user = socket.assigns.current_scope.user
    changeset = Accounts.change_user_email(user, params, validate_unique: false)

    # The same address in other letters is the address of the account.
    changeset =
      if String.downcase(Ecto.Changeset.get_field(changeset, :email) || "") ==
           String.downcase(user.email),
         do: Ecto.Changeset.add_error(changeset, :email, "This is your email address now."),
         else: changeset

    with {:valid, true} <- {:valid, changeset.valid?},
         {:sudo, true} <- {:sudo, Accounts.sudo_mode?(user)},
         new = Ecto.Changeset.apply_action!(changeset, :insert),
         :ok <- Limit.email(new.email, socket.assigns.address) do
      # The email goes in a task: the answer comes at once for each
      # address, so its time does not tell who has an account. The task
      # takes the language of the page for the email.
      locale = Gettext.get_locale(DIY.Gettext)

      Task.Supervisor.start_child(DIY.Tasks, fn ->
        Gettext.put_locale(DIY.Gettext, locale)
        change_email(user, new)
      end)

      {:noreply,
       put_flash(
         socket,
         :info,
         gettext("We sent a link to the new address. Open it to change the address.")
       )}
    else
      {:valid, false} ->
        {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}

      {:sudo, false} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Sign in again to change your email address."))
         |> push_navigate(to: ~p"/users/log-in")}

      {:error, :many} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("The app sent too many emails today. Try again tomorrow.")
         )}
    end
  end

  # Only a confirmed account keeps its address from a change: an account
  # that nobody confirmed goes soon, and the link checks the address again.
  # An error of the email goes to the log, with only its kind.
  #
  # An error or an exit (for example of the storage) goes to the log with
  # only its kind: never the address.
  defp change_email(user, new) do
    with {:error, reason} <- send_change(user, new),
         do: Logger.warning("The email of a change of address did not go (#{kind(reason)})")
  catch
    kind, reason ->
      Logger.warning("The email of a change of address did not go (#{kind(kind, reason)})")
  end

  defp send_change(user, new) do
    case Accounts.get_user_by_email(new.email) do
      %{confirmed_at: %DateTime{}} ->
        {:ok, :taken}

      _free ->
        Accounts.deliver_user_update_email_instructions(
          new,
          user.email,
          &UserAuth.mail_url(~p"/users/settings/confirm-email/#{&1}")
        )
    end
  end

  defp kind(reason) when is_tuple(reason), do: inspect(elem(reason, 0))
  defp kind(%{__struct__: struct}), do: inspect(struct)
  defp kind(reason) when is_atom(reason), do: inspect(reason)
  defp kind(_reason), do: "other"

  defp kind(:error, reason) when is_exception(reason), do: inspect(reason.__struct__)
  defp kind(kind, _reason), do: inspect(kind)
end
