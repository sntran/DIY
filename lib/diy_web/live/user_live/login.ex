defmodule DIYWeb.UserLive.Login do
  @moduledoc """
  The page to sign in (`/users/log-in`). It also makes an account.

  - The link of an email: an address with no account gets a new account,
    and the link of its email confirms it. The page tells the same for
    each address, so it does not tell who has an account.
  - A password: only for an account that has one (the page of the
    account adds it). The form goes to `DIYWeb.UserSessionController`.

  A person who is signed in comes here to sign in again: only a recent
  sign-in can change the email address, the password, or delete the
  account (`DIY.Accounts.sudo_mode?/2`).
  """
  use DIYWeb, :live_view

  alias DIY.Accounts
  alias DIY.Accounts.{Limit, User}
  alias DIYWeb.{AccountComponents, UserAuth}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <section id="sign-in" class="space-y-6">
        <h1 class="text-2xl font-bold">
          {if @current_scope, do: gettext("Sign in again"), else: gettext("Sign in")}
        </h1>
        <p :if={@current_scope} class="text-sm">
          {gettext(
            "To change your email address or your password, or to delete your account, sign in again."
          )}
        </p>
        <p :if={!@current_scope} class="text-sm">
          {gettext(
            "An account keeps your saved houses. Then you can open them on each device, with no long link."
          )}
        </p>

        <.form for={@form} id="login-email" phx-submit="submit_magic" class="space-y-2">
          <AccountComponents.field
            field={@form[:email]}
            type="email"
            label={gettext("Email address")}
            autocomplete="username"
            readonly={!!@current_scope}
            required
          />
          <button class="btn btn-sm btn-primary w-full">{gettext("Send me a link")}</button>
          <p class="text-xs opacity-70">
            {gettext("If you have no account, the link makes one. The link ends in 15 minutes.")}
          </p>
        </.form>

        <details id="login-password-box" class="space-y-2">
          <summary class="cursor-pointer text-sm">{gettext("Sign in with a password")}</summary>
          <.form
            for={@password_form}
            id="login-password"
            action={~p"/users/log-in"}
            phx-submit="submit_password"
            phx-trigger-action={@trigger_submit}
            class="space-y-2 pt-2"
          >
            <AccountComponents.field
              field={@password_form[:email]}
              type="email"
              label={gettext("Email address")}
              autocomplete="username"
              readonly={!!@current_scope}
              required
            />
            <AccountComponents.field
              field={@password_form[:password]}
              type="password"
              label={gettext("Password")}
              autocomplete="current-password"
              required
            />
            <label class="flex items-center gap-2 text-sm">
              <input
                type="checkbox"
                name={@password_form[:remember_me].name}
                value="true"
                class="checkbox checkbox-sm"
              />
              {gettext("Stay signed in on this device for 14 days")}
            </label>
            <button class="btn btn-sm w-full">{gettext("Sign in")}</button>
          </.form>
        </details>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    email =
      Phoenix.Flash.get(socket.assigns.flash, :email) ||
        (socket.assigns.current_scope && socket.assigns.current_scope.user.email)

    {:ok,
     assign(socket,
       form: to_form(%{"email" => email}, as: "user", id: "magic"),
       password_form: to_form(%{"email" => email}, as: "user", id: "password"),
       trigger_submit: false,
       address: DIYWeb.Address.socket_key(socket)
     )}
  end

  @impl true
  def handle_event("submit_password", _params, socket),
    do: {:noreply, assign(socket, :trigger_submit, true)}

  def handle_event("submit_magic", %{"user" => %{"email" => email}}, socket) do
    changeset = User.email_changeset(%User{}, %{email: email}, validate_unique: false)

    with true <- changeset.valid?,
         :ok <- Limit.email(email, socket.assigns.address),
         {:ok, user} <- Accounts.user_for_email(email),
         {:ok, _email} <-
           Accounts.deliver_login_instructions(user, &UserAuth.mail_url(~p"/users/log-in/#{&1}")) do
      {:noreply,
       put_flash(
         socket,
         :info,
         gettext("We sent a link to %{email}. Open the link to sign in.", email: email)
       )}
    else
      false ->
        {:noreply,
         assign(socket, :form, to_form(changeset, as: "user", id: "magic", action: :validate))}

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
end
