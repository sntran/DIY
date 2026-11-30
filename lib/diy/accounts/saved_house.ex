defmodule DIY.Accounts.SavedHouse do
  @moduledoc """
  A saved house of an account (`DIY.Accounts.save_house/2`): a name, and
  the `DATA` of the link of a shared house (`DIY.Share`). The page of the
  account opens it with the long link `/s/DATA`. It has what the link has:
  the house of today, the kWh of the months, and the ZIP code when the
  person keeps it.
  """
  use Ecto.Schema
  use Gettext, backend: DIY.Gettext

  import Ecto.Changeset

  # The longest name of a saved house.
  @max_name 80

  schema "saved_houses" do
    field(:name, :string)
    field(:data, :string)
    belongs_to(:user, DIY.Accounts.User)

    timestamps(type: :utc_datetime)
  end

  @doc """
  The changes of a saved house. The name has 1 to #{@max_name} characters,
  and the `DATA` must open as a shared house (`DIY.Share.decode/1`).
  """
  def changeset(house, attrs) do
    house
    |> cast(attrs, [:name, :data])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name], message: dgettext_noop("errors", "Type a name."))
    |> validate_length(:name,
      max: @max_name,
      message: dgettext_noop("errors", "Use 80 characters or fewer.")
    )
    |> validate_required([:data], message: dgettext_noop("errors", "The house is not complete."))
    # Two tabs that save the same house at the same time: the second
    # insert gets this error.
    |> unique_constraint([:user_id, :data],
      message: dgettext_noop("errors", "This house is in your account.")
    )
    |> validate_change(:data, fn :data, data ->
      case DIY.Share.decode(data) do
        {:ok, _build, _summary} -> []
        {:error, _reason} -> [data: dgettext_noop("errors", "The house is not complete.")]
      end
    end)
  end
end
