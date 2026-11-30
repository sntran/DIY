defmodule DIY.Accounts.User do
  @moduledoc """
  A person with an account (`DIY.Accounts`): an email address, and a hash
  of a password when the person adds one. The hash is Argon2, with the
  costs of `config/config.exs`. A query loads the hash only when it asks
  for it (`with_hash/1`).

  The messages of the errors are keys of the domain `errors` of
  `DIY.Gettext`: the page shows them in its language
  (`DIYWeb.AccountComponents.error/1`).
  """
  use Ecto.Schema
  use Gettext, backend: DIY.Gettext

  import Ecto.Changeset

  # The longest email address, and the lengths of a password. Argon2 can
  # take a long password, but a long one needs more time of the VM.
  @max_email 160
  @min_password 12
  @max_password 72

  schema "users" do
    field(:email, :string)
    # No field has `redact: true`: that makes an implementation of
    # Inspect, and beam.com then warns at each compile of this module (the
    # protocols of its Elixir are consolidated). The hash is not in a
    # loaded account (`load_in_query: false`), so a log of an account
    # never shows it. Only the check of a password loads it.
    field(:password, :string, virtual: true)
    field(:hashed_password, :string, load_in_query: false)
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
    |> validate_required([:email], message: dgettext_noop("errors", "Type your email address."))
    |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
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

  @doc """
  The changes of a new password.

  The option `hash_password` (true by default) puts the hash of the
  password in the changes, and removes the password: the log never shows
  it. The checks of a form that a person types set it to false.
  """
  def password_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:password])
    |> validate_confirmation(:password,
      message: dgettext_noop("errors", "The two passwords are not the same.")
    )
    |> validate_required([:password], message: dgettext_noop("errors", "Type a password."))
    |> validate_length(:password,
      min: @min_password,
      message: dgettext_noop("errors", "Use 12 characters or more.")
    )
    |> validate_length(:password,
      max: @max_password,
      message: dgettext_noop("errors", "Use 72 characters or fewer.")
    )
    |> hash(Keyword.get(opts, :hash_password, true))
  end

  defp hash(changeset, true) when changeset.valid? do
    password = get_change(changeset, :password)

    changeset
    |> put_change(:hashed_password, Argon2.hash_pwd_salt(password))
    |> delete_change(:password)
  end

  defp hash(changeset, _hash?), do: changeset

  @doc "The query of the accounts, with the hash of the password."
  def with_hash(query \\ __MODULE__) do
    import Ecto.Query
    select_merge(query, [u], %{hashed_password: u.hashed_password})
  end

  @doc "The change that confirms the email address of an account: now."
  def confirm_changeset(user), do: change(user, confirmed_at: DateTime.utc_now(:second))

  @doc """
  True when the password is the password of the account. With no account,
  or no password, it hashes all the same: the time of the answer does not
  tell if the account exists.
  """
  def valid_password?(%__MODULE__{hashed_password: hash}, password)
      when is_binary(hash) and byte_size(password) > 0,
      do: Argon2.verify_pass(password, hash)

  def valid_password?(_user, _password) do
    Argon2.no_user_verify()
    false
  end
end
