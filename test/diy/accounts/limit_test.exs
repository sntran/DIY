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

  test "a password try counts 20 a day for an address, and 100 for an IP address" do
    for _ <- 1..20, do: :ok = Limit.password("a@example.com", "ip1", @day)
    assert Limit.password("a@example.com", "ip2", @day) == {:error, :many}

    for n <- 1..80, do: :ok = Limit.password("#{n}@example.com", "ip1", @day)
    assert Limit.password("z@example.com", "ip1", @day) == {:error, :many}
  end

  test "with no IP address, nothing goes" do
    assert Limit.email("a@example.com", nil, @day) == {:error, :many}
    assert Limit.password("a@example.com", nil, @day) == {:error, :many}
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
