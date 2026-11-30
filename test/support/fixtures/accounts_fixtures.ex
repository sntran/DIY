defmodule DIY.AccountsFixtures do
  @moduledoc """
  The accounts of the tests (`DIY.Accounts`): new accounts, tokens of
  emails, and saved houses.
  """

  import Ecto.Query

  alias DIY.Accounts

  def unique_user_email, do: "user#{System.unique_integer()}@example.com"
  def valid_user_password, do: "hello world!"

  def unconfirmed_user_fixture do
    {:ok, user} = Accounts.user_for_email(unique_user_email())

    user
  end

  def user_fixture do
    user = unconfirmed_user_fixture()

    token =
      extract_user_token(fn url ->
        Accounts.deliver_login_instructions(user, url)
      end)

    {:ok, {user, _expired_tokens}} =
      Accounts.login_user_by_magic_link(token)

    user
  end

  def set_password(user) do
    {:ok, {user, _expired_tokens}} =
      Accounts.update_user_password(user, %{password: valid_user_password()})

    user
  end

  def extract_user_token(fun) do
    {:ok, captured_email} = fun.(&"[TOKEN]#{&1}[TOKEN]")
    [_, token | _] = String.split(captured_email.text_body, "[TOKEN]")
    token
  end

  def override_token_authenticated_at(token, authenticated_at) when is_binary(token) do
    DIY.Repo.update_all(
      from(t in Accounts.UserToken,
        where: t.token == ^token
      ),
      set: [authenticated_at: authenticated_at]
    )
  end

  def generate_user_magic_link_token(user) do
    {encoded_token, user_token} = Accounts.UserToken.build_email_token(user, "login")
    DIY.Repo.insert!(user_token)
    {encoded_token, user_token.token}
  end

  def offset_user_token(token, amount_to_add, unit) do
    dt = DateTime.add(DateTime.utc_now(:second), amount_to_add, unit)

    DIY.Repo.update_all(
      from(ut in Accounts.UserToken, where: ut.token == ^token),
      set: [inserted_at: dt, authenticated_at: dt]
    )
  end

  @doc """
  The attributes of a saved house: a name, and the DATA of the link of a
  preset house (`DIY.Share`). A different `months` gives a different
  DATA (the kWh of each month).
  """
  def house_attrs(opts \\ []) do
    preset = %{size: 1800, year: 2005, floors: 2, heat: "gas", lot: nil}
    {house, rooms, items} = DIY.House.preset(preset)
    {:ok, build} = DIY.Build.choose_door(DIY.Build.new(), "my_house")
    {:ok, build} = DIY.Build.set_zip(build, "75070")
    build = DIY.Build.put_house(build, house, rooms, items)
    months = Keyword.get(opts, :months, 1)
    summary = DIY.Share.summary(List.duplicate(900 + months, 12), 1890, "en")
    {:ok, data} = DIY.Share.encode(build, summary)
    %{name: Keyword.get(opts, :name, "My house"), data: data}
  end
end
