defmodule DIY.Accounts.UserNotifier do
  @moduledoc """
  The emails of the accounts (`DIY.Mailer`), as text, in the language of
  the page that asks for them (`DIY.Gettext`). The sender is the address
  of `config :diy, :mail_from`.
  """
  use Gettext, backend: DIY.Gettext

  import Swoosh.Email

  alias DIY.Accounts.User
  alias DIY.Mailer

  defp deliver(recipient, subject, body) do
    email =
      new()
      |> to(recipient)
      |> from(Application.fetch_env!(:diy, :mail_from))
      |> subject(subject)
      |> text_body(body)

    with {:ok, _metadata} <- Mailer.deliver(email), do: {:ok, email}
  end

  @doc "The email with the link to change the email address to `user.email`."
  def deliver_update_email_instructions(user, url) do
    deliver(user.email, gettext("Change the email address of your account"), """
    #{gettext("Open this link to use this email address for your account of Small Steps Home:")}

    #{url}

    #{gettext("The link ends in 7 days. If you did not ask for this change, do not open the link.")}
    """)
  end

  @doc """
  The email with the link to sign in. For an account with no confirmed
  address, the email tells that the link makes the account.
  """
  def deliver_login_instructions(%User{confirmed_at: nil} = user, url) do
    deliver(user.email, gettext("Make your account of Small Steps Home"), """
    #{gettext("Open this link to make your account of Small Steps Home and sign in:")}

    #{url}

    #{gettext("The link ends in 15 minutes. If you did not ask for an account, do not open the link. Then the app deletes this email address after the link ends.")}
    """)
  end

  def deliver_login_instructions(user, url) do
    deliver(user.email, gettext("Sign in to Small Steps Home"), """
    #{gettext("Open this link to sign in to your account of Small Steps Home:")}

    #{url}

    #{gettext("The link ends in 15 minutes. If you did not ask to sign in, do not open the link.")}
    """)
  end
end
