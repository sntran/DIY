defmodule DIY.AccountsTest do
  use DIY.DataCase

  alias DIY.Accounts
  alias DIY.Accounts.{SavedHouse, Scope, User, UserToken}
  alias DIY.Repo

  import DIY.AccountsFixtures
  import Ecto.Query, only: [from: 2]

  describe "get_user_by_email/1" do
    test "does not return the user if the email does not exist" do
      refute Accounts.get_user_by_email("unknown@example.com")
    end

    test "returns the user if the email exists" do
      %{id: id} = user = user_fixture()
      assert %User{id: ^id} = Accounts.get_user_by_email(user.email)
    end
  end

  describe "get_user_by_email_and_password/2" do
    test "does not return the user if the email does not exist" do
      refute Accounts.get_user_by_email_and_password("unknown@example.com", "hello world!")
    end

    test "does not return the user if the password is not valid" do
      user = user_fixture() |> set_password()
      refute Accounts.get_user_by_email_and_password(user.email, "invalid")
    end

    test "returns the user if the email and password are valid" do
      %{id: id} = user = user_fixture() |> set_password()

      assert %User{id: ^id} =
               Accounts.get_user_by_email_and_password(user.email, valid_user_password())
    end
  end

  describe "user_for_email/1" do
    test "a bad address gives the errors" do
      {:error, changeset} = Accounts.user_for_email("")
      assert %{email: ["Type your email address."]} = errors_on(changeset)

      {:error, changeset} = Accounts.user_for_email("not valid")
      assert %{email: ["An email address has one @ and no spaces."]} = errors_on(changeset)

      {:error, changeset} = Accounts.user_for_email(String.duplicate("db", 100))
      assert "This email address is too long." in errors_on(changeset).email
    end

    test "an address with an account gives that account, in any case of the letters" do
      %{id: id, email: email} = user_fixture()
      assert {:ok, %User{id: ^id}} = Accounts.user_for_email(email)
      assert {:ok, %User{id: ^id}} = Accounts.user_for_email(String.upcase(email))
    end

    test "a new address makes an account with no password and no confirmed address" do
      email = unique_user_email()
      {:ok, user} = Accounts.user_for_email(email)
      assert user.email == email
      assert is_nil(user.hashed_password)
      assert is_nil(user.confirmed_at)
      assert is_nil(user.password)
    end
  end

  describe "sudo_mode?/2" do
    test "validates the authenticated_at time" do
      now = DateTime.utc_now()

      assert Accounts.sudo_mode?(%User{authenticated_at: DateTime.utc_now()})
      assert Accounts.sudo_mode?(%User{authenticated_at: DateTime.add(now, -19, :minute)})
      refute Accounts.sudo_mode?(%User{authenticated_at: DateTime.add(now, -21, :minute)})

      # minute override
      refute Accounts.sudo_mode?(
               %User{authenticated_at: DateTime.add(now, -11, :minute)},
               -10
             )

      # not authenticated
      refute Accounts.sudo_mode?(%User{})
    end
  end

  describe "change_user_email/3" do
    test "returns a user changeset" do
      assert %Ecto.Changeset{} = changeset = Accounts.change_user_email(%User{})
      assert changeset.required == [:email]
    end
  end

  describe "deliver_user_update_email_instructions/3" do
    setup do
      %{user: user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_update_email_instructions(user, "current@example.com", url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "change:current@example.com"
    end
  end

  describe "update_user_email/2" do
    setup do
      user = unconfirmed_user_fixture()
      email = unique_user_email()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_update_email_instructions(%{user | email: email}, user.email, url)
        end)

      %{user: user, token: token, email: email}
    end

    test "updates the email with a valid token", %{user: user, token: token, email: email} do
      assert {:ok, %{email: ^email}} = Accounts.update_user_email(user, token)
      changed_user = Repo.get!(User, user.id)
      assert changed_user.email != user.email
      assert changed_user.email == email
      refute Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email with invalid token", %{user: user} do
      assert Accounts.update_user_email(user, "oops") ==
               {:error, :invalid}

      # A token that is not base64.
      assert Accounts.update_user_email(user, "!!") == {:error, :invalid}

      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email if user email changed", %{user: user, token: token} do
      assert Accounts.update_user_email(%{user | email: "current@example.com"}, token) ==
               {:error, :invalid}

      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email if token expired", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])

      assert Accounts.update_user_email(user, token) ==
               {:error, :invalid}

      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "change_user_password/3" do
    test "returns a user changeset" do
      assert %Ecto.Changeset{} = changeset = Accounts.change_user_password(%User{})
      assert changeset.required == [:password]
    end

    test "allows fields to be set" do
      changeset =
        Accounts.change_user_password(
          %User{},
          %{
            "password" => "new valid password"
          },
          hash_password: false
        )

      assert changeset.valid?
      assert get_change(changeset, :password) == "new valid password"
      assert is_nil(get_change(changeset, :hashed_password))
    end
  end

  describe "update_user_password/2" do
    setup do
      %{user: user_fixture()}
    end

    test "validates password", %{user: user} do
      {:error, changeset} =
        Accounts.update_user_password(user, %{
          password: "not valid",
          password_confirmation: "another"
        })

      assert %{
               password: ["Use 12 characters or more."],
               password_confirmation: ["The two passwords are not the same."]
             } = errors_on(changeset)
    end

    test "validates maximum values for password for security", %{user: user} do
      too_long = String.duplicate("db", 100)

      {:error, changeset} =
        Accounts.update_user_password(user, %{password: too_long})

      assert "Use 72 characters or fewer." in errors_on(changeset).password

      {:error, changeset} = Accounts.update_user_password(user, %{})
      assert "Type a password." in errors_on(changeset).password
    end

    test "updates the password", %{user: user} do
      {:ok, {user, expired_tokens}} =
        Accounts.update_user_password(user, %{
          password: "new valid password"
        })

      assert expired_tokens == []
      assert is_nil(user.password)
      assert Accounts.get_user_by_email_and_password(user.email, "new valid password")
    end

    test "deletes all tokens of the account, and no other token", %{user: user} do
      other = Accounts.generate_user_session_token(user_fixture())
      _ = Accounts.generate_user_session_token(user)
      {:ok, {_, _}} = Accounts.update_user_password(user, %{password: "new valid password"})
      refute Repo.get_by(UserToken, user_id: user.id)
      assert Accounts.get_user_by_session_token(other)
    end

    test "deletes all tokens for the given user", %{user: user} do
      _ = Accounts.generate_user_session_token(user)

      {:ok, {_, _}} =
        Accounts.update_user_password(user, %{
          password: "new valid password"
        })

      refute Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "generate_user_session_token/1" do
    setup do
      %{user: user_fixture()}
    end

    test "generates a token", %{user: user} do
      token = Accounts.generate_user_session_token(user)
      assert user_token = Repo.get_by(UserToken, token: token)
      assert user_token.context == "session"
      assert user_token.authenticated_at != nil

      # Creating the same token for another user should fail
      assert_raise Ecto.ConstraintError, fn ->
        Repo.insert!(%UserToken{
          token: user_token.token,
          user_id: user_fixture().id,
          context: "session"
        })
      end
    end

    test "a new token deletes the tokens of more than 14 days", %{user: user} do
      old = Accounts.generate_user_session_token(user)
      offset_user_token(old, -15, :day)
      new = Accounts.generate_user_session_token(user)
      refute Repo.get_by(UserToken, token: old)
      assert Repo.get_by(UserToken, token: new)
    end

    test "duplicates the authenticated_at of given user in new token", %{user: user} do
      user = %{user | authenticated_at: DateTime.add(DateTime.utc_now(:second), -3600)}
      token = Accounts.generate_user_session_token(user)
      assert user_token = Repo.get_by(UserToken, token: token)
      assert user_token.authenticated_at == user.authenticated_at
      assert DateTime.compare(user_token.inserted_at, user.authenticated_at) == :gt
    end
  end

  describe "get_user_by_session_token/1" do
    setup do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      %{user: user, token: token}
    end

    test "returns user by token", %{user: user, token: token} do
      assert {session_user, token_inserted_at} = Accounts.get_user_by_session_token(token)
      assert session_user.id == user.id
      assert session_user.authenticated_at != nil
      assert token_inserted_at != nil
    end

    test "does not return user for invalid token" do
      refute Accounts.get_user_by_session_token("oops")
    end

    test "does not return user for expired token", %{token: token} do
      dt = ~N[2020-01-01 00:00:00]
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: dt, authenticated_at: dt])
      refute Accounts.get_user_by_session_token(token)
    end
  end

  describe "get_user_by_magic_link_token/1" do
    setup do
      user = user_fixture()
      {encoded_token, _hashed_token} = generate_user_magic_link_token(user)
      %{user: user, token: encoded_token}
    end

    test "returns user by token", %{user: user, token: token} do
      assert session_user = Accounts.get_user_by_magic_link_token(token)
      assert session_user.id == user.id
    end

    test "does not return user for invalid token" do
      refute Accounts.get_user_by_magic_link_token("oops")
    end

    test "does not return user for expired token", %{token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      refute Accounts.get_user_by_magic_link_token(token)
    end
  end

  describe "login_user_by_magic_link/1" do
    test "confirms the account and deletes all its tokens" do
      user = unconfirmed_user_fixture()
      refute user.confirmed_at
      {encoded_token, hashed_token} = generate_user_magic_link_token(user)

      assert {:ok, {user, [%{token: ^hashed_token}]}} =
               Accounts.login_user_by_magic_link(encoded_token)

      assert user.confirmed_at
      refute Repo.get_by(UserToken, user_id: user.id)
    end

    test "signs in a confirmed account once, and gives no token to disconnect" do
      user = user_fixture()
      assert user.confirmed_at
      {encoded_token, _hashed_token} = generate_user_magic_link_token(user)
      assert {:ok, {^user, []}} = Accounts.login_user_by_magic_link(encoded_token)
      # The link works once.
      assert {:error, :not_found} = Accounts.login_user_by_magic_link(encoded_token)
      # A token that is not base64.
      assert {:error, :not_found} = Accounts.login_user_by_magic_link("!!")
    end

    test "an account with no confirmed address and a password gets no sign-in" do
      user = unconfirmed_user_fixture()
      {1, nil} = Repo.update_all(User, set: [hashed_password: "hashed"])
      {encoded_token, _hashed_token} = generate_user_magic_link_token(user)

      assert Accounts.login_user_by_magic_link(encoded_token) == {:error, :unconfirmed_password}
    end
  end

  describe "delete_user_session_token/1" do
    test "deletes the token" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      assert Accounts.delete_user_session_token(token) == :ok
      refute Accounts.get_user_by_session_token(token)
    end
  end

  describe "deliver_login_instructions/2" do
    setup do
      %{user: unconfirmed_user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Accounts.deliver_login_instructions(user, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "login"
    end
  end

  describe "the accounts that nobody confirms" do
    test "go after 15 minutes with no new link, with their tokens" do
      old = unconfirmed_user_fixture()
      {_token, _hash} = generate_user_magic_link_token(old)
      fresh = unconfirmed_user_fixture()
      waiting = unconfirmed_user_fixture()
      confirmed = user_fixture()
      past = DateTime.add(DateTime.utc_now(:second), -20, :minute)

      for user <- [old, waiting, confirmed] do
        Repo.update_all(from(u in User, where: u.id == ^user.id), set: [inserted_at: past])
      end

      Repo.update_all(from(t in UserToken, where: t.user_id == ^old.id), set: [inserted_at: past])
      # An account of 20 minutes with a new link stays: the link still works.
      generate_user_magic_link_token(waiting)

      {:ok, _user} = Accounts.user_for_email(unique_user_email())

      refute Repo.get(User, old.id)
      refute Repo.get_by(UserToken, user_id: old.id)
      assert Repo.get(User, fresh.id)
      assert Repo.get(User, waiting.id)
      assert Repo.get(User, confirmed.id)
    end
  end

  describe "the hash of the password" do
    test "a loaded account does not have it" do
      user = user_fixture() |> set_password()
      refute Repo.get!(User, user.id).hashed_password
      refute Accounts.get_user_by_email(user.email).hashed_password

      refute Accounts.get_user_by_email_and_password(user.email, valid_user_password()).hashed_password

      assert Repo.one(User.with_hash()).hashed_password =~ "$argon2id$"
    end
  end

  describe "change_user_email/3 with the check of the unique address" do
    test "the same address, and the address of a different account, give errors" do
      user = user_fixture()
      other = user_fixture()

      changeset = Accounts.change_user_email(user, %{email: user.email})
      assert "This is your email address now." in errors_on(changeset).email

      changeset = Accounts.change_user_email(user, %{email: other.email})
      assert "An account has this email address." in errors_on(changeset).email
    end
  end

  describe "delete_user/1" do
    test "deletes the tokens, the saved houses and the account, and no other account" do
      user = user_fixture()
      other = user_fixture()
      token = Accounts.generate_user_session_token(user)
      {:ok, _house} = Accounts.save_house(Scope.for_user(user), house_attrs())
      {:ok, _house} = Accounts.save_house(Scope.for_user(other), house_attrs())

      assert {:ok, [%UserToken{token: ^token}]} = Accounts.delete_user(Scope.for_user(user))
      refute Repo.get(User, user.id)
      refute Accounts.get_user_by_session_token(token)
      assert Repo.aggregate(SavedHouse, :count) == 1
      assert Repo.get(User, other.id)
    end
  end

  describe "the saved houses" do
    setup do
      %{scope: Scope.for_user(user_fixture())}
    end

    test "a saved house is in the list, the last saved first", %{scope: scope} do
      assert Accounts.list_houses(scope) == []
      {:ok, first} = Accounts.save_house(scope, house_attrs(name: "First"))
      {:ok, second} = Accounts.save_house(scope, house_attrs(name: "Second", months: 2))
      assert Enum.map(Accounts.list_houses(scope), & &1.id) == [second.id, first.id]

      # The same DATA again changes the name: no second row.
      {:ok, again} = Accounts.save_house(scope, house_attrs(name: "  Again  "))
      assert again.id == first.id
      assert again.name == "Again"
      assert length(Accounts.list_houses(scope)) == 2
    end

    test "a bad name or DATA gives the errors", %{scope: scope} do
      {:error, changeset} = Accounts.save_house(scope, %{name: " ", data: "1x"})

      assert errors_on(changeset) == %{
               name: ["Type a name."],
               data: ["The house is not complete."]
             }

      {:error, changeset} =
        Accounts.save_house(scope, house_attrs(name: String.duplicate("a", 81)))

      assert errors_on(changeset) == %{name: ["Use 80 characters or fewer."]}

      {:error, changeset} = Accounts.save_house(scope, %{name: "No data"})
      assert errors_on(changeset) == %{data: ["The house is not complete."]}

      # Two tabs that save the same house at the same time: the index
      # refuses the second row.
      {:ok, house} = Accounts.save_house(scope, house_attrs())

      {:error, changeset} =
        %SavedHouse{user_id: house.user_id}
        |> SavedHouse.changeset(house_attrs())
        |> Repo.insert()

      assert errors_on(changeset) == %{user_id: ["This house is in your account."]}
    end

    test "an account has 20 saved houses at most", %{scope: scope} do
      for n <- 1..Accounts.max_houses(),
          do: {:ok, _} = Accounts.save_house(scope, house_attrs(months: n))

      assert Accounts.save_house(scope, house_attrs(months: 99)) == {:error, :many}
      # The same DATA as a saved house still saves.
      assert {:ok, _house} = Accounts.save_house(scope, house_attrs(months: 1))
    end

    test "a delete removes only a house of the account", %{scope: scope} do
      other = Scope.for_user(user_fixture())
      {:ok, mine} = Accounts.save_house(scope, house_attrs())
      {:ok, theirs} = Accounts.save_house(other, house_attrs())

      assert Accounts.delete_house(scope, theirs.id) == :ok
      assert Accounts.delete_house(scope, mine.id) == :ok
      assert Accounts.list_houses(scope) == []
      assert [%{id: id}] = Accounts.list_houses(other)
      assert id == theirs.id
    end
  end

  describe "the emails" do
    test "the email to sign in tells if the link makes the account" do
      user = unconfirmed_user_fixture()
      {:ok, email} = Accounts.deliver_login_instructions(user, &"https://x/#{&1}")
      assert email.subject == "Make your account of Small Steps Home"
      assert email.from == {"Small Steps Home", "noreply@mkfifo.com"}

      user = user_fixture()
      {:ok, email} = Accounts.deliver_login_instructions(user, &"https://x/#{&1}")
      assert email.subject == "Sign in to Small Steps Home"
      assert email.text_body =~ "https://x/"
    end

    test "the email is in the language of the process" do
      user = user_fixture()
      Gettext.put_locale(DIY.Gettext, "es")
      {:ok, email} = Accounts.deliver_login_instructions(user, &"https://x/#{&1}")
      assert email.subject == "Inicie sesión en Small Steps Home"
    end
  end
end
