defmodule DIYWeb.UserLive.Confirmation do
  @moduledoc """
  The page of the link of an email (`/users/log-in/TOKEN`). The link does
  not sign in when it opens: a program that reads emails can open it
  first. The person clicks the button, and the form goes to
  `DIYWeb.UserSessionController` with the token. A link of an account
  with no confirmed address makes the account.
  """
  use DIYWeb, :live_view

  alias DIY.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <section id="confirm" class="space-y-6">
        <h1 class="text-2xl font-bold">
          {if @user.confirmed_at, do: gettext("Sign in"), else: gettext("Make your account")}
        </h1>
        <p class="text-sm">{@user.email}</p>
        <.form
          for={@form}
          id="confirm-form"
          phx-submit="submit"
          action={~p"/users/log-in"}
          phx-trigger-action={@trigger_submit}
          class="space-y-2"
        >
          <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
          <label :if={!@current_scope} class="flex items-center gap-2 text-sm">
            <input
              type="checkbox"
              name={@form[:remember_me].name}
              value="true"
              class="checkbox checkbox-sm"
            />
            {gettext("Stay signed in on this device for 14 days")}
          </label>
          <button class="btn btn-sm btn-primary w-full">
            {if @user.confirmed_at,
              do: gettext("Sign in"),
              else: gettext("Make my account and sign in")}
          </button>
        </.form>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    if user = Accounts.get_user_by_magic_link_token(token) do
      {:ok,
       assign(socket,
         user: user,
         form: to_form(%{"token" => token}, as: "user"),
         trigger_submit: false
       )}
    else
      {:ok,
       socket
       |> put_flash(:error, gettext("This link ended, or it is not correct. Ask for a new link."))
       |> push_navigate(to: ~p"/users/log-in")}
    end
  end

  @impl true
  def handle_event("submit", %{"user" => params}, socket),
    do: {:noreply, assign(socket, form: to_form(params, as: "user"), trigger_submit: true)}
end
