defmodule DIY.Accounts.SweepTest do
  use DIY.DataCase

  import DIY.AccountsFixtures
  import Ecto.Query, only: [from: 2]

  alias DIY.Accounts.{Sweep, User}
  alias DIY.Repo

  test "the sweep deletes an old account that nobody confirmed at its start, and then again" do
    old = unconfirmed_user_fixture()
    past = DateTime.add(DateTime.utc_now(:second), -20, :minute)
    Repo.update_all(from(u in User, where: u.id == ^old.id), set: [inserted_at: past])

    # The test is not async: the sweep shares the connection of the
    # sandbox. Its first sweep runs at its start.
    pid = start_supervised!({Sweep, name: :sweep_test, every: 20})
    :sys.get_state(pid)
    refute Repo.get(User, old.id)

    # The next sweeps run by themselves.
    again = unconfirmed_user_fixture()
    Repo.update_all(from(u in User, where: u.id == ^again.id), set: [inserted_at: past])
    Process.sleep(100)
    :sys.get_state(pid)
    refute Repo.get(User, again.id)
  end
end

defmodule DIY.Accounts.SweepErrorTest do
  # The errors of a sweep, with a function that fails.
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias DIY.Accounts.Sweep

  test "an error of the storage waits for the next sweep" do
    log =
      capture_log(fn ->
        run = fn -> raise Exqlite.Error, message: "disk I/O error" end
        pid = start_supervised!({Sweep, name: :sweep_error, every: 60_000, run: run})
        :sys.get_state(pid)
        assert Process.alive?(pid)
      end)

    assert log =~ "The sweep of the accounts failed (Exqlite.Error)"
    refute log =~ "disk I/O"
  end

  test "an exit, for example while the database starts again, waits for the next sweep too" do
    log =
      capture_log(fn ->
        run = fn -> exit(:noproc) end
        pid = start_supervised!({Sweep, name: :sweep_exit, every: 60_000, run: run})
        :sys.get_state(pid)
        assert Process.alive?(pid)
      end)

    assert log =~ "The sweep of the accounts failed (:exit)"
  end
end
