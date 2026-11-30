defmodule DIY.Accounts.LimitTest do
  # The table of the counts is of the VM: the tests are not async.
  use ExUnit.Case
  use ExUnitProperties

  alias DIY.Accounts.Limit

  @day ~D[2026-11-30]

  setup do
    :ets.match_delete(Limit, {{:_, :_, :_}, :_})
    :ok
  end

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

  test "a refused try adds no row: the table grows only with the emails that go" do
    for n <- 1..20, do: :ok = Limit.email("#{n}@example.com", "ip1", @day)
    rows = :ets.info(Limit, :size)

    for n <- 1..1_000, do: {:error, :many} = Limit.email("other#{n}@example.com", "ip1", @day)
    assert :ets.info(Limit, :size) == rows

    # A refused try of the limit of all the persons adds no row either.
    for n <- 1..480, do: :ok = Limit.email("#{n}@example.com", "ip#{n + 1}", @day)
    rows = :ets.info(Limit, :size)
    for n <- 1..100, do: {:error, :many} = Limit.email("new#{n}@example.com", "new#{n}", @day)
    assert :ets.info(Limit, :size) == rows
  end

  test "a new day deletes the counts of the days before" do
    :ok = Limit.email("a@example.com", "ip1", @day)
    :ok = Limit.email("a@example.com", "ip1", Date.add(@day, 1))
    refute :ets.match_object(Limit, {{:_, :_, Date.to_gregorian_days(@day)}, :_}) != []
  end

  test "with no IP address, nothing goes" do
    assert Limit.email("a@example.com", nil, @day) == {:error, :many}
  end

  property "a refused email counts nothing: an address gets 5 emails in any order of tries" do
    check all(tries <- list_of(member_of(~w(a b c)), max_length: 40)) do
      :ets.match_delete(Limit, {{:_, :_, :_}, :_})
      results = for email <- tries, do: {email, Limit.email(email, "ip-#{email}", @day)}

      for email <- ~w(a b c) do
        sent = Enum.count(results, &(&1 == {email, :ok}))
        assert sent == min(5, Enum.count(tries, &(&1 == email)))
      end
    end
  end
end
