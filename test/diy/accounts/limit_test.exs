defmodule DIY.Accounts.LimitTest do
  use DIY.DataCase
  use ExUnitProperties

  alias DIY.Accounts.Limit
  alias DIY.Repo

  @day ~D[2026-11-30]

  defp rows, do: Repo.aggregate(Limit, :count)

  test "an address gets 5 emails a day, in any case of the letters, and again the next day" do
    for _ <- 1..5, do: assert(Limit.email("a@example.com", "ip1", @day) == :ok)
    assert Limit.email(" A@Example.com", "ip2", @day) == {:error, :many}
    assert Limit.email("b@example.com", "ip1", @day) == :ok
    assert Limit.email("a@example.com", "ip1", Date.add(@day, 1)) == :ok
  end

  test "an IP address sends 20 emails a day, and all the persons 500" do
    for n <- 1..20, do: :ok = Limit.email("#{n}@example.com", "ip1", @day)
    assert Limit.email("x@example.com", "ip1", @day) == {:error, :many}

    for n <- 1..480, do: :ok = Limit.email("#{n}@example.com", "ip#{n + 1}", @day)
    assert Limit.email("y@example.com", "ip999", @day) == {:error, :many}
  end

  test "the counts are in the table, with no address in it" do
    for _ <- 1..5, do: :ok = Limit.email("a@example.com", "ip1", @day)
    # The table has no address: only keys.
    keys = Repo.all(Limit) |> Enum.map(& &1.key)
    refute Enum.any?(keys, &(&1 =~ "example.com" or &1 == "ip1"))
    assert Limit.email("a@example.com", "ip2", @day) == {:error, :many}
  end

  test "a refused try adds no row: the table grows only with the emails that go" do
    for n <- 1..20, do: :ok = Limit.email("#{n}@example.com", "ip1", @day)
    before = rows()

    for n <- 1..100, do: {:error, :many} = Limit.email("other#{n}@example.com", "ip1", @day)
    assert rows() == before

    # A refused try of the limit of all the persons adds no row either.
    for n <- 1..480, do: :ok = Limit.email("#{n}@example.com", "ip#{n + 1}", @day)
    before = rows()
    for n <- 1..20, do: {:error, :many} = Limit.email("new#{n}@example.com", "new#{n}", @day)
    assert rows() == before
  end

  test "a count of a new day deletes the counts of the days before" do
    :ok = Limit.email("a@example.com", "ip1", @day)
    :ok = Limit.email("a@example.com", "ip1", Date.add(@day, 1))
    assert Enum.all?(Repo.all(Limit), &(&1.day == Date.to_gregorian_days(@day) + 1))
  end

  test "delete_old deletes the counts of the days before, with no new count" do
    :ok = Limit.email("a@example.com", "ip1", @day)
    assert Limit.delete_old(Date.add(@day, 1)) == :ok
    assert rows() == 0
  end

  test "the sweep deletes the counts of the days before" do
    :ok = Limit.email("a@example.com", "ip1", Date.add(Date.utc_today(), -1))
    DIY.Accounts.delete_unconfirmed()
    assert rows() == 0
  end

  test "with no IP address, nothing goes" do
    assert Limit.email("a@example.com", nil, @day) == {:error, :many}
  end

  property "a refused email counts nothing: an address gets 5 emails in any order of tries" do
    check all(tries <- list_of(member_of(~w(a b c)), max_length: 30), max_runs: 25) do
      Repo.delete_all(Limit)
      results = for email <- tries, do: {email, Limit.email(email, "ip-#{email}", @day)}

      for email <- ~w(a b c) do
        sent = Enum.count(results, &(&1 == {email, :ok}))
        assert sent == min(5, Enum.count(tries, &(&1 == email)))
      end
    end
  end
end
