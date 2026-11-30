defmodule DIYWeb.UserLive.Settings do
  @moduledoc """
  The page of the account (`/users/settings`): the saved houses
  (`DIY.Accounts.list_houses/1`), and the button to sign out. After a
  recent sign-in (`DIY.Accounts.sudo_mode?/2`), it also changes the email
  address and the password, and deletes the account. The link of the
  email to change the address comes back here
  (`/users/settings/confirm-email/TOKEN`).
  """
  use DIYWeb, :live_view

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
          {gettext(
            "To change your email address or your password, or to delete your account, sign in again."
          )}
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

          <.form
            for={@password_form}
            id="password-form"
            action={~p"/users/update-password"}
            method="post"
            phx-change="validate_password"
            phx-submit="update_password"
            phx-trigger-action={@trigger_submit}
            class="space-y-2"
          >
            <h2 class="text-lg font-bold">{gettext("Your password")}</h2>
            <p class="text-xs opacity-70">
              {gettext("A password is not necessary: you can always sign in with a link by email.")}
            </p>
            <input type="hidden" name={@password_form[:email].name} value={@current_scope.user.email} />
            <AccountComponents.field
              field={@password_form[:password]}
              type="password"
              label={gettext("New password")}
              autocomplete="new-password"
              required
            />
            <AccountComponents.field
              field={@password_form[:password_confirmation]}
              type="password"
              label={gettext("The new password again")}
              autocomplete="new-password"
            />
            <button class="btn btn-sm">{gettext("Set the password")}</button>
          </.form>

          <div class="space-y-2">
            <h2 class="text-lg font-bold">{gettext("Delete your account")}</h2>
            <p class="text-xs opacity-70">
              {gettext("The app deletes your email address, your password and your saved houses.")}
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
     |> assign(
       :password_form,
       to_form(Accounts.change_user_password(user, %{}, hash_password: false))
     )
     |> assign(:trigger_submit, false)
     |> assign(:address, DIYWeb.Address.socket_key(socket))}
  end

  @impl true
  def handle_event("delete_house", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    :ok = Accounts.delete_house(scope, String.to_integer(id))
    {:noreply, assign(socket, :houses, Accounts.list_houses(scope))}
  end

  def handle_event("validate_email", %{"user" => params}, socket) do
    form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_email(params, validate_unique: false)
      |> to_form(action: :validate)

    {:noreply, assign(socket, :email_form, form)}
  end

  def handle_event("update_email", %{"user" => params}, socket) do
    user = socket.assigns.current_scope.user

    changeset = Accounts.change_user_email(user, params)

    with true <- changeset.valid? and socket.assigns.sudo,
         new = Ecto.Changeset.apply_action!(changeset, :insert),
         :ok <- Limit.email(new.email, socket.assigns.address),
         {:ok, _email} <-
           Accounts.deliver_user_update_email_instructions(
             new,
             user.email,
             &UserAuth.mail_url(~p"/users/settings/confirm-email/#{&1}")
           ) do
      {:noreply,
       put_flash(
         socket,
         :info,
         gettext("We sent a link to the new address. Open it to change the address.")
       )}
    else
      false ->
        {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}

      {:error, :many} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("The app sent too many emails today. Try again tomorrow.")
         )}

      {:error, _reason} ->
        {:noreply,
         put_flash(socket, :error, gettext("The app cannot send the email now. Try again later."))}
    end
  end

  def handle_event("validate_password", %{"user" => params}, socket) do
    form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_password(params, hash_password: false)
      |> to_form(action: :validate)

    {:noreply, assign(socket, :password_form, form)}
  end

  def handle_event("update_password", %{"user" => params}, socket) do
    case Accounts.change_user_password(socket.assigns.current_scope.user, params,
           hash_password: false
         ) do
      %{valid?: true} = changeset ->
        {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

      changeset ->
        {:noreply, assign(socket, :password_form, to_form(changeset, action: :insert))}
    end
  end
end
