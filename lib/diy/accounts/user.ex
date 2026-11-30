defmodule DIY.Accounts.User do
  @moduledoc """
  A person with an account (`DIY.Accounts`): an email address. An account
  has no password: a person signs in with a link by email.

  The messages of the errors are keys of the domain `errors` of
  `DIY.Gettext`: the page shows them in its language
  (`DIYWeb.AccountComponents.error/1`).
  """
  use Ecto.Schema
  use Gettext, backend: DIY.Gettext

  import Ecto.Changeset

  # The longest email address.
  @max_email 160

  schema "users" do
    field(:email, :string)
    field(:confirmed_at, :utc_datetime)
    field(:authenticated_at, :utc_datetime, virtual: true)

    timestamps(type: :utc_datetime)
  end

  @doc """
  The changes of a new account, or of a new email address.

  The option `validate_unique` (true by default) makes sure that no other
  account has the address, and that the address changes. The checks of a
  form that a person types set it to false.
  """
  def email_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:email])
    |> update_change(:email, &String.trim/1)
    |> validate_required([:email], message: dgettext_noop("errors", "Type your email address."))
    |> validate_format(:email, ~r/\A[^@,;\s]+@[^@,;\s]+\z/,
      message: dgettext_noop("errors", "An email address has one @ and no spaces.")
    )
    |> validate_length(:email,
      max: @max_email,
      message: dgettext_noop("errors", "This email address is too long.")
    )
    |> unique(Keyword.get(opts, :validate_unique, true))
  end

  defp unique(changeset, false), do: changeset

  defp unique(changeset, true) do
    message = dgettext_noop("errors", "An account has this email address.")

    changeset =
      changeset
      |> unsafe_validate_unique(:email, DIY.Repo, message: message)
      |> unique_constraint(:email, message: message)

    if get_field(changeset, :email) && get_change(changeset, :email) == nil,
      do:
        add_error(changeset, :email, dgettext_noop("errors", "This is your email address now.")),
      else: changeset
  end

  @doc "The change that confirms the email address of an account: now."
  def confirm_changeset(user), do: change(user, confirmed_at: DateTime.utc_now(:second))
end
