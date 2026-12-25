defmodule DIY.Accounts.Migration do
  @moduledoc """
  The tables of the accounts (`DIY.Accounts`): the users, their tokens,
  their saved houses, and the counts of the emails of a day. Like
  `DIY.Links.Migration`, it is a module that the boot runs
  (`DIY.Links.migrate/1`), and it makes only what is not there: each
  statement commits alone in the storage of a Durable Object.
  """
  use Ecto.Migration

  def change do
    create_if_not_exists table(:users) do
      add(:email, :string, null: false, collation: :nocase)
      add(:confirmed_at, :utc_datetime)

      timestamps(type: :utc_datetime)
    end

    create_if_not_exists(unique_index(:users, [:email]))

    create_if_not_exists table(:users_tokens) do
      add(:user_id, references(:users, on_delete: :delete_all), null: false)
      add(:token, :binary, null: false, size: 32)
      add(:context, :string, null: false)
      add(:sent_to, :string)
      add(:authenticated_at, :utc_datetime)

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create_if_not_exists(index(:users_tokens, [:user_id]))
    create_if_not_exists(unique_index(:users_tokens, [:context, :token]))

    # A saved house: the DATA of the link of a shared house (DIY.Share).
    create_if_not_exists table(:saved_houses) do
      add(:user_id, references(:users, on_delete: :delete_all), null: false)
      add(:name, :string, null: false)
      add(:data, :text, null: false)

      timestamps(type: :utc_datetime)
    end

    create_if_not_exists(unique_index(:saved_houses, [:user_id, :data]))

    # The counts of the emails of a day (DIY.Accounts.Limit). The key is
    # an HMAC: the table keeps no email address and no IP address.
    create_if_not_exists table(:email_counts, primary_key: false) do
      add(:kind, :string, primary_key: true)
      add(:key, :string, primary_key: true)
      add(:day, :integer, primary_key: true)
      add(:count, :integer, null: false)
    end

    create_if_not_exists(index(:email_counts, [:day]))
  end
end
