defmodule DIYWeb.DeviceTest do
  use DIYWeb.ConnCase, async: true
  use ExUnitProperties

  import Phoenix.LiveViewTest

  alias DIY.Build

  defp stored(build), do: %{"text" => Build.to_json(build), "stamp" => build.stamp}

  defp door(door) do
    {:ok, build} = Build.choose_door(Build.new(), door)
    build
  end

  # A correct build that is too large for the page.
  defp large, do: Build.to_json(door("planning")) <> String.duplicate(" ", 512 * 1024)

  defp mount(conn), do: elem(live_isolated(conn, DIYWeb.DeviceLive), 1)

  defp open(conn, payload) do
    view = mount(conn)
    render_hook(view, "device:restore", payload)
    view
  end

  defp empty, do: %{"text" => nil, "stamp" => ""}
  defp failed, do: Map.put(empty(), "failed", true)

  defp edit(view), do: render_click(view, "edit", %{})

  # The build and the state of the protocol of a LiveView.
  defp build(view), do: :sys.get_state(view.pid).socket.assigns.build
  defp device(view), do: :sys.get_state(view.pid).socket.assigns.device

  # Does the page say that the device has the build?
  defp saved?(view), do: DIYWeb.Device.saved?(%{build: build(view), device: device(view)})

  defp flash(view, kind), do: view |> element("#flash-#{kind}") |> render()

  # The save that the LiveView pushed last.
  defp save(view) do
    assert_push_event view, "device:save", save
    save
  end

  test "the page waits for the restore, and a click before it changes nothing", %{conn: conn} do
    view = mount(conn)
    assert render(view) =~ "waiting"
    edit(view)
    refute_push_event view, "device:save", _save
  end

  test "a restore shows the stored build, and the next save comes from it", %{conn: conn} do
    first = door("planning")
    view = open(conn, stored(first))
    assert build(view) == first
    assert saved?(view)

    edit(view)
    assert %{base: base, backup: false, text: text} = save(view)
    assert base == first.stamp
    {:ok, next} = Build.from_json(text)
    assert next.revision == 2
    refute saved?(view)

    render_hook(view, "device:saved", %{"stamp" => next.stamp})
    assert saved?(view)
  end

  test "a text that is not a build gives a new build, and the next save keeps a copy", %{
    conn: conn
  } do
    view = open(conn, %{"text" => "not a build", "stamp" => "x"})
    assert flash(view, :info) =~ "keeps a copy of the old one"
    assert build(view).revision == 0

    edit(view)
    assert %{base: "x", backup: true} = save(view)

    edit(view)
    assert %{backup: false} = save(view)
  end

  test "a failed save on an unreadable text asks for the copy again", %{conn: conn} do
    view = open(conn, %{"text" => "not a build", "stamp" => "x"})
    edit(view)
    assert %{backup: true, epoch: epoch} = save(view)

    render_hook(view, "device:error", %{"error" => "full", "stamp" => "x", "epoch" => epoch})
    edit(view)
    assert %{backup: true, base: "x", epoch: epoch} = save(view)

    # A failed save on a different stored build does not ask for a copy.
    render_hook(view, "device:error", %{"error" => "full", "stamp" => "y", "epoch" => epoch})
    edit(view)
    assert %{backup: false, base: "y", epoch: epoch} = save(view)

    # After a save, the store has no unreadable text.
    render_hook(view, "device:saved", %{"stamp" => "z"})
    render_hook(view, "device:error", %{"error" => "full", "stamp" => "x", "epoch" => epoch})
    edit(view)
    assert %{backup: false} = save(view)
  end

  # The other tab wrote over the unreadable text, and kept its copy. A second
  # copy would go over it.
  test "a tab that takes the build of a different tab does not ask for a copy", %{conn: conn} do
    other = door("planning")

    for event <- ["device:changed", "device:conflict"] do
      view = open(conn, %{"text" => "not a build", "stamp" => ""})
      render_hook(view, event, Map.put(stored(other), "epoch", device(view).epoch))
      assert build(view) == other

      edit(view)
      assert %{backup: false, base: base, epoch: epoch} = save(view)
      assert base == other.stamp

      # An error with the stamp of the old text.
      render_hook(view, "device:error", %{"error" => "full", "stamp" => "", "epoch" => epoch})
      edit(view)
      assert %{backup: false, base: ""} = save(view)
    end
  end

  test "a restore that is not a text, or is too large, gives a new build with a copy", %{
    conn: conn
  } do
    for text <- [false, %{"version" => 1}, large()] do
      view = open(conn, %{"text" => text, "stamp" => "x"})
      assert flash(view, :info) =~ "keeps a copy of the old one"
      edit(view)
      assert %{base: "x", backup: true} = save(view)

      # A second restore changes nothing.
      before = build(view)
      render_hook(view, "device:restore", %{"text" => 5, "stamp" => "y"})
      render_hook(view, "device:restore", stored(door("my_house")))
      assert build(view) == before
    end
  end

  test "a restore with no text at all is not an empty store", %{conn: conn} do
    view = open(conn, %{"stamp" => "x"})
    assert flash(view, :info) =~ "keeps a copy of the old one"
    edit(view)
    assert %{base: "x", backup: true} = save(view)
  end

  test "a build of an old version is a text that the page cannot read", %{conn: conn} do
    view = open(conn, %{"text" => ~s({"version": 0}), "stamp" => "x"})
    assert flash(view, :info) =~ "keeps a copy of the old one"
  end

  test "a build of a newer version stops the saves, until a build of this version", %{
    conn: conn
  } do
    view = open(conn, %{"text" => ~s({"version": 2}), "stamp" => "x"})
    assert flash(view, :error) =~ "comes from a newer version"

    edit(view)
    refute_push_event view, "device:save", _save

    render_hook(view, "device:changed", stored(door("planning")))
    edit(view)
    assert %{text: _} = save(view)
  end

  test "a build that is too large for the device does not go to it" do
    socket = %Phoenix.LiveView.Socket{
      assigns: %{
        __changed__: %{},
        flash: %{},
        build: Build.new(),
        device: %{base: "", epoch: 1, backup: false, newer: false}
      }
    }

    large = %Build{revision: 1, stamp: String.duplicate("x", 512 * 1024)}
    socket = DIYWeb.Device.put_build(socket, large)
    assert socket.assigns.build == Build.new()
    assert socket.assigns.flash["error"] =~ "too large"
  end

  test "a conflict of the epoch shows the stored build, in a new epoch", %{conn: conn} do
    view = open(conn, empty())
    edit(view)
    %{epoch: epoch} = save(view)

    other = door("planning")
    render_hook(view, "device:conflict", Map.put(stored(other), "epoch", epoch))
    assert flash(view, :info) =~ "A different tab changed this build"
    assert build(view) == other
    assert saved?(view)

    edit(view)
    assert %{base: base, epoch: new_epoch} = save(view)
    assert base == other.stamp
    assert new_epoch != epoch
  end

  test "a stored build after a failed read shows, and the page tells the cause", %{conn: conn} do
    first = door("planning")
    view = open(conn, failed())
    assert build(view).revision == 0
    edit(view)
    %{epoch: epoch} = save(view)
    render_hook(view, "device:conflict", Map.put(stored(first), "epoch", epoch))
    assert flash(view, :info) =~ "The first read of the build on this device failed."
    assert build(view) == first

    # A later conflict comes from a different tab.
    edit(view)
    %{epoch: epoch} = save(view)
    render_hook(view, "device:conflict", Map.put(stored(door("my_house")), "epoch", epoch))
    assert flash(view, :info) =~ "A different tab changed this build"
  end

  test "after a failed read, a save tells the page what the device has", %{conn: conn} do
    # The store was empty.
    view = open(conn, failed())
    edit(view)
    save(view)
    render_hook(view, "device:saved", %{"stamp" => build(view).stamp, "copy" => false})

    # The store had a text that the page cannot read.
    other = open(conn, failed())
    edit(other)
    %{epoch: epoch} = save(other)
    render_hook(other, "device:conflict", %{"text" => "x", "stamp" => "x", "epoch" => epoch})
    save(other)

    for view <- [view, other] do
      edit(view)
      %{epoch: epoch} = save(view)
      render_hook(view, "device:conflict", Map.put(stored(door("planning")), "epoch", epoch))
      assert flash(view, :info) =~ "A different tab changed this build"
    end
  end

  # The read of the store failed, so the page did not know the text. The text
  # has no build to show: the page keeps the change of the user.
  test "a conflict with a text that the page cannot read keeps the build, and a copy", %{
    conn: conn
  } do
    for text <- ["not a build", ~s({"version": 0}), false, large()] do
      view = open(conn, empty())
      edit(view)
      %{text: mine, epoch: epoch} = save(view)
      conflict = %{"text" => text, "stamp" => "x", "epoch" => epoch}
      render_hook(view, "device:conflict", conflict)

      assert flash(view, :info) =~ "keeps a copy of that build in Settings, and saves this one"
      assert %{text: ^mine, base: "x", backup: true, epoch: new_epoch} = save(view)
      assert new_epoch != epoch
      refute saved?(view)

      # A failed save asks for the copy again, and an old answer does nothing.
      render_hook(view, "device:conflict", conflict)

      render_hook(view, "device:error", %{"error" => "full", "stamp" => "x", "epoch" => new_epoch})

      edit(view)
      assert %{base: "x", backup: true, text: next} = save(view)
      {:ok, next} = Build.from_json(next)
      assert next.revision == 2

      render_hook(view, "device:saved", %{"stamp" => next.stamp, "copy" => false})
      assert saved?(view)
    end
  end

  test "a conflict with a build of a newer version stops the saves", %{conn: conn} do
    view = open(conn, empty())
    edit(view)
    %{epoch: epoch} = save(view)
    newer = %{"text" => ~s({"version": 2}), "stamp" => "x", "epoch" => epoch}
    render_hook(view, "device:conflict", newer)
    assert flash(view, :error) =~ "comes from a newer version"
    refute flash(view, :info) =~ "A different tab"
    edit(view)
    refute_push_event view, "device:save", _save
  end

  test "the page tells about a copy that the hook kept on its own", %{conn: conn} do
    view = open(conn, empty())
    edit(view)
    save(view)
    render_hook(view, "device:saved", %{"stamp" => build(view).stamp, "copy" => false})
    refute flash(view, :info) =~ "keeps a copy"
    render_hook(view, "device:saved", %{"stamp" => build(view).stamp, "copy" => true})
    assert flash(view, :info) =~ "keeps a copy of that build in Settings, and saves this one"
    assert saved?(view)
  end

  test "a conflict of an old epoch changes no build", %{conn: conn} do
    view = open(conn, empty())
    edit(view)
    %{epoch: epoch} = save(view)
    mine = build(view)
    render_hook(view, "device:conflict", Map.put(stored(door("planning")), "epoch", epoch + 1))
    refute flash(view, :info) =~ "A different tab changed this build"
    assert build(view) == mine
  end

  test "a conflict with an empty store saves the build again on it", %{conn: conn} do
    view = open(conn, empty())
    edit(view)
    %{text: text, epoch: epoch} = save(view)

    render_hook(view, "device:conflict", %{"text" => nil, "stamp" => "", "epoch" => epoch})
    assert %{text: ^text, base: "", epoch: new_epoch} = save(view)
    assert new_epoch != epoch
  end

  test "a conflict or an error before the restore changes nothing", %{conn: conn} do
    view = mount(conn)
    render_hook(view, "device:conflict", Map.put(stored(door("planning")), "epoch", 1))
    render_hook(view, "device:error", %{"error" => "x", "stamp" => "", "epoch" => 1})
    assert build(view) == nil
  end

  test "a newer build of a different tab shows at once", %{conn: conn} do
    view = open(conn, empty())
    other = door("planning")
    render_hook(view, "device:changed", stored(other))
    assert build(view) == other
    assert saved?(view)

    edit(view)
    assert %{base: base} = save(view)
    assert base == other.stamp
    refute saved?(view)
  end

  test "after a build of a different tab, the answer to an old save changes nothing", %{
    conn: conn
  } do
    view = open(conn, empty())
    edit(view)
    %{epoch: epoch} = save(view)
    other = Build.change(door("planning"), & &1)
    render_hook(view, "device:changed", stored(other))
    edit(view)
    mine = build(view)
    assert mine.revision == other.revision + 1
    render_hook(view, "device:conflict", Map.put(stored(other), "epoch", epoch))
    assert build(view) == mine
  end

  test "an older build, a text that is not a build, or a write before the restore changes nothing",
       %{conn: conn} do
    mine = Build.change(door("my_house"), & &1)
    view = open(conn, stored(mine))
    render_hook(view, "device:changed", stored(door("planning")))
    render_hook(view, "device:changed", %{"text" => "x", "stamp" => ""})
    assert build(view) == mine

    waiting = mount(conn)
    render_hook(waiting, "device:changed", stored(door("my_house")))
    assert build(waiting) == nil
  end

  test "a failed write keeps the build, and the next save comes from the stored build", %{
    conn: conn
  } do
    first = door("my_house")
    view = open(conn, stored(first))
    edit(view)
    %{epoch: epoch} = save(view)
    mine = build(view)

    render_hook(view, "device:error", %{
      "error" => "full",
      "stamp" => first.stamp,
      "epoch" => epoch
    })

    assert flash(view, :error) =~ "This device did not save the build: full"
    assert build(view) == mine
    refute saved?(view)

    edit(view)
    assert %{base: base, epoch: new_epoch} = save(view)
    assert base == first.stamp
    assert new_epoch != epoch
  end

  test "the message about a failed save goes when a save works", %{conn: conn} do
    view = open(conn, empty())
    edit(view)
    %{epoch: epoch} = save(view)
    error = %{"error" => "full", "stamp" => "", "epoch" => epoch}
    render_hook(view, "device:error", error)
    edit(view)
    assert flash(view, :error) =~ "This device did not save the build: full"
    render_hook(view, "device:saved", %{"stamp" => build(view).stamp})
    refute flash(view, :error) =~ "This device did not save"

    # A different error stays.
    render_hook(view, "device:error", error)
    render_click(view, "error", %{"text" => "A different error"})
    render_hook(view, "device:saved", %{"stamp" => build(view).stamp})
    assert flash(view, :error) =~ "A different error"
  end

  test "the message about a failed save goes when the page shows the stored build", %{
    conn: conn
  } do
    view = open(conn, empty())
    edit(view)
    %{epoch: epoch} = save(view)
    render_hook(view, "device:error", %{"error" => "full", "stamp" => "", "epoch" => epoch})
    edit(view)
    %{epoch: epoch} = save(view)
    render_hook(view, "device:conflict", Map.put(stored(door("planning")), "epoch", epoch))
    refute flash(view, :error) =~ "This device did not save"
    assert flash(view, :info) =~ "A different tab changed this build"
  end

  # The page made two changes, and the first save got a conflict. The error of
  # the second save comes when the page shows the stored build.
  test "an error of a save before a conflict changes nothing", %{conn: conn} do
    view = open(conn, empty())
    edit(view)
    %{epoch: epoch} = save(view)
    other = door("planning")
    render_hook(view, "device:conflict", Map.put(stored(other), "epoch", epoch))
    before = device(view)

    render_hook(view, "device:error", %{"error" => "full", "stamp" => "", "epoch" => epoch})
    refute flash(view, :error) =~ "This device did not save the build"
    assert {build(view), device(view)} == {other, before}
  end

  # The page took the build of a different tab, and told nothing. The change of
  # the user is not on the device: the error tells it. A conflict before the
  # change of the user does not stop this message.
  test "an error of a save before a build of a different tab only shows", %{conn: conn} do
    view = open(conn, empty())
    edit(view)
    %{epoch: epoch} = save(view)
    render_hook(view, "device:conflict", Map.put(stored(door("planning")), "epoch", epoch))
    edit(view)
    %{epoch: epoch} = save(view)
    other = "planning" |> door() |> Build.change(& &1) |> Build.change(& &1)
    render_hook(view, "device:changed", stored(other))
    before = device(view)

    render_hook(view, "device:error", %{"error" => "full", "stamp" => "", "epoch" => epoch})
    assert flash(view, :error) =~ "This device did not save the build: full"
    assert build(view) == other
    assert %{device(view) | error: nil} == before
  end

  test "an error of a save before a reconnect shows, also after the restore", %{conn: conn} do
    view = mount(conn)
    render_hook(view, "device:error", %{"error" => "full", "stamp" => "", "epoch" => 1})
    first = door("planning")
    render_hook(view, "device:restore", stored(first))
    assert flash(view, :error) =~ "This device did not save the build: full"
    assert build(view) == first
  end

  test "an event with bad parameters, or a large text, changes nothing", %{conn: conn} do
    view = open(conn, empty())
    before = {build(view), device(view)}

    for {event, params} <- [
          {"device:restore", %{"text" => 5}},
          {"device:saved", %{"stamp" => 1}},
          {"device:conflict", %{"text" => "x"}},
          {"device:conflict", %{"text" => large(), "stamp" => "", "epoch" => 1}},
          {"device:changed", %{}},
          {"device:changed", %{"text" => false, "stamp" => ""}},
          {"device:changed", %{"text" => large(), "stamp" => ""}},
          {"device:error", %{"error" => nil}},
          {"device:other", %{}}
        ] do
      render_hook(view, event, params)
      assert {build(view), device(view)} == before
    end
  end

  test "saved? is false before the restore" do
    refute DIYWeb.Device.saved?(%{build: nil, device: %{saved: nil}})
  end

  # Two tabs, as in specs/Device.tla: real LiveViews, and a fake device with
  # the compare and set of assets/js/device.js. The test is the hook of each
  # tab: it takes the saves in order, keeps its queue on a conflict, and
  # sends what it sees of the store on one channel, in order. A write puts a
  # read of the store in the queue of the other tab. A restart of a tab is a
  # reconnect (a new LiveView, the same hook and queue). After random steps,
  # the test gives all the messages: then each tab shows the stored build
  # (the same stamp) and tells that the device has it, and its next save
  # comes from it. At each step, a tab tells this only for a build that was
  # in the store.
  property "two tabs show the stored build in the end", %{conn: conn} do
    check all(
            steps <-
              list_of(
                {member_of([0, 1]), member_of([:edit, :edit, :hook, :hook, :view, :restart])},
                max_length: 30
              ),
            max_runs: 100
          ) do
      state = device_with(nil, conn)
      state = Enum.reduce(steps, state, &checked_step(&1, &2, conn))
      state = drain(state, conn)

      for t <- 0..1 do
        view = state.tabs[t].view
        stamp = if state.store, do: state.store["stamp"], else: ""
        assert build(view).stamp == stamp
        assert saved?(view)

        edit(view)
        assert %{base: ^stamp} = save(view)
      end
    end
  end

  # The store has a text that the page cannot read, with a stamp or with no
  # stamp. The two tabs saw it, or the read of the first tab failed. A save
  # can fail: with no space (:full), or before the read of the store
  # (:refuse). A read can fail too (:refuse). After each step, the store has
  # the text, or the device has its copy.
  property "two tabs keep a text that the page cannot read", %{conn: conn} do
    # A copy over the copy needs some steps in order: so the lists are long,
    # with few faults.
    name =
      frequency([{2, :edit}, {4, :hook}, {4, :view}, {1, member_of([:restart, :full, :refuse])}])

    check all(
            text <- member_of(["not a build", ~s({"version": 0, "stamp": "x"})]),
            start <- member_of([[], [{0, :restart}, {0, :refuse}, {0, :view}]]),
            steps <- list_of({member_of([0, 1]), name}, min_length: 20, max_length: 40),
            max_runs: 100
          ) do
      state = text |> device_with(conn) |> drain(conn)
      (start ++ steps) |> Enum.reduce(state, &checked_step(&1, &2, conn)) |> drain(conn)
    end
  end

  # EditsStay of specs/Device.tla. With one tab, no other person changes the
  # build: so the page keeps each change, with each text in the store, and with
  # tasks that fail. The user can remove the data of the site (:clear). When
  # the device has a copy, the page told the user. In the end, the next change
  # saves all the build.
  property "one tab keeps each change, and tells about the copy", %{conn: conn} do
    name = frequency([{3, :edit}, {4, :hook}, {4, :view}, {2, :refuse}, {1, :full}, {1, :clear}])
    texts = [nil, "not a build", ~s({"version": 0, "stamp": "x"}), %{"not" => "a text"}]

    check all(text <- member_of(texts), steps <- list_of(name, max_length: 40), max_runs: 100) do
      state =
        for name <- steps ++ [:edit], reduce: device_with(text, conn) do
          state ->
            state = checked_step({0, name}, state, conn)
            view = state.tabs[0].view
            edits = if name == :edit and build(view), do: state.edits + 1, else: state.edits
            if build(view), do: assert(build(view).revision == edits)
            %{state | edits: edits}
        end

      view = state.tabs[0].view
      state = drain(state, conn)
      if state.copy, do: assert(flash(view, :info) =~ "keeps a copy")

      edit(view)
      state = state |> collect(0) |> drain(conn)
      assert build(view).revision == state.edits + 1
      assert saved?(view)
      assert state.store["text"] == Build.to_json(build(view))
    end
  end

  # With one tab, no message tells about a different tab, also when the
  # stored build is correct and the first read fails. When the device has the
  # build of the page, no message tells that a save failed.
  property "the messages of one tab agree with its device", %{conn: conn} do
    name = frequency([{3, :edit}, {4, :hook}, {4, :view}, {2, :refuse}, {1, :full}, {1, :clear}])
    texts = [nil, "not a build", door("planning")]

    check all(
            text <- member_of(texts),
            start <- member_of([[], [:refuse, :view, :edit]]),
            steps <- list_of(name, max_length: 40),
            max_runs: 100
          ) do
      for name <- start ++ steps, reduce: device_with(text, conn) do
        state ->
          state = step({0, name}, state, conn)
          view = state.tabs[0].view
          refute render(view) =~ "A different tab"
          if saved?(view), do: refute(render(view) =~ "This device did not save the build")
          state
      end
    end
  end

  # A device with a text (or nil) in its store, and two tabs. old: this text.
  # copy: the text under the key "backup". stamps: each stamp that was in the
  # store. edits: the number of the changes of a test with one tab.
  defp device_with(%Build{} = build, conn) do
    %{device_with(nil, conn) | store: stored(build), stamps: ["", build.stamp]}
  end

  defp device_with(text, conn) do
    stamp = if is_binary(text) and text =~ "stamp", do: "x", else: ""

    %{
      store: text && %{"text" => text, "stamp" => stamp},
      old: text,
      copy: nil,
      stamps: [""],
      edits: 0,
      tabs: %{0 => tab(conn), 1 => tab(conn)}
    }
  end

  defp tab(conn), do: %{view: mount(conn), queue: [:read], inbox: []}

  # A step, and after it the checks of the status of its tab and of the copy.
  defp checked_step({t, _name} = step, state, conn) do
    state = step(step, state, conn)
    view = state.tabs[t].view
    if saved?(view), do: assert(build(view).stamp in state.stamps)
    if state.old, do: assert(state.old in [state.store && state.store["text"], state.copy])
    state
  end

  defp step({t, :edit}, state, _conn) do
    edit(state.tabs[t].view)
    collect(state, t)
  end

  defp step({t, :hook}, state, _conn) do
    case state.tabs[t].queue do
      [] ->
        state

      [:read | rest] ->
        state
        |> put_in([:tabs, t, :queue], rest)
        |> tell(t, {"device:restore", stored_text(state)})

      # The news of a write of the other tab: read the store.
      [:check | rest] ->
        state
        |> put_in([:tabs, t, :queue], rest)
        |> tell(t, {"device:changed", stored_text(state)})

      [save | rest] ->
        state = put_in(state, [:tabs, t, :queue], rest)

        if stamp(state) == save.base do
          {:ok, build} = Build.from_json(save.text)
          text = %{"text" => save.text, "stamp" => build.stamp}

          # The hook also keeps a copy of each text with no stamp.
          own? = state.store != nil and not save.backup and stamp(state) == ""
          copy? = state.store != nil and (save.backup or own?)
          copy = if copy?, do: state.store["text"], else: state.copy

          %{state | store: text, copy: copy, stamps: [build.stamp | state.stamps]}
          |> tell(t, {"device:saved", %{"stamp" => build.stamp, "copy" => own?}})
          |> update_in([:tabs, 1 - t, :queue], &(&1 ++ [:check]))
        else
          tell(state, t, {"device:conflict", Map.put(stored_text(state), "epoch", save.epoch)})
        end
    end
  end

  # A save or a read that fails. The error has the base of the save. With no
  # space, a different stamp gives a conflict before the write. A read that
  # fails gives an empty store and "failed" at a restore, and no news.
  defp step({t, fail}, state, _conn) when fail in [:full, :refuse] do
    stored = stamp(state)

    case state.tabs[t].queue do
      [%{base: base, epoch: epoch} | rest] when fail == :refuse or base == stored ->
        state
        |> put_in([:tabs, t, :queue], rest)
        |> tell(t, {"device:error", %{"error" => "x", "stamp" => base, "epoch" => epoch}})

      [:read | rest] when fail == :refuse ->
        state
        |> put_in([:tabs, t, :queue], rest)
        |> tell(t, {"device:restore", failed()})

      [:check | rest] when fail == :refuse ->
        put_in(state, [:tabs, t, :queue], rest)

      _queue ->
        state
    end
  end

  defp step({t, :view}, state, _conn) do
    case state.tabs[t].inbox do
      [] ->
        state

      [{event, payload} | rest] ->
        render_hook(state.tabs[t].view, event, payload)
        state |> put_in([:tabs, t, :inbox], rest) |> collect(t)
    end
  end

  # The user removes the data of the site, with the copy.
  defp step({_t, :clear}, state, _conn), do: %{state | store: nil, old: nil, copy: nil}

  # A reconnect: a new LiveView, with the hook and its queue. The new read
  # replaces the old reads of the queue.
  defp step({t, :restart}, state, conn) do
    view = mount(conn)

    update_in(state, [:tabs, t], fn tab ->
      %{tab | view: view, queue: Enum.reject(tab.queue, &(&1 == :read)) ++ [:read], inbox: []}
    end)
  end

  defp stamp(%{store: nil}), do: ""
  defp stamp(%{store: %{"stamp" => stamp}}), do: stamp

  defp stored_text(%{store: nil}), do: %{"text" => nil, "stamp" => ""}
  # The hook sends false for a value that is not a text.
  defp stored_text(%{store: %{"text" => text} = store}) do
    %{store | "text" => if(is_binary(text), do: text, else: false)}
  end

  defp tell(state, t, message), do: update_in(state, [:tabs, t, :inbox], &(&1 ++ [message]))

  # The saves that the LiveView of the tab pushed.
  defp collect(state, t) do
    receive do
      {_ref, {:push_event, "device:save", save}} ->
        state |> update_in([:tabs, t, :queue], &(&1 ++ [save])) |> collect(t)
    after
      0 -> state
    end
  end

  defp drain(state, conn) do
    if Enum.all?(0..1, &(state.tabs[&1].queue == [] and state.tabs[&1].inbox == [])) do
      state
    else
      Enum.reduce(0..1, state, fn t, state ->
        state
        |> then(&checked_step({t, :hook}, &1, conn))
        |> then(&checked_step({t, :view}, &1, conn))
      end)
      |> drain(conn)
    end
  end
end
