defmodule DIYWeb.Device do
  @moduledoc """
  The LiveView part of the protocol of the build on the device. The hook
  `Device` of the page (`assets/js/device.js`) is the device part. The
  TLA+ model `specs/Device.tla` checks the protocol: each event here is an
  action of the model.

  A LiveView with `on_mount DIYWeb.Device` gets these assigns:

  - `:build`: the `DIY.Build` of the page. It is `nil` until the hook sends
    the stored build.
  - `:device`: the state of the protocol:
    - `restoring`: the LiveView waits for the stored build.
    - `base`: the stamp of the stored build that the next save comes from.
    - `epoch`: a number for the builds that the page shows. A new LiveView
      has a new epoch, and the epoch changes when the page takes a build
      from outside. An answer to a save of an old epoch changes nothing.
    - `saved`: the stamp of the stored build that the page took from the
      device, or saved there, last.
    - `backup`: the next save keeps a copy of the stored text, because the
      page cannot read it. It ends when the page takes a build that it can
      read: a different tab wrote over the text, and kept the copy.
    - `unreadable`: the stamp of that text. A failed save on it asks for the
      copy again.
    - `read_failed`: the read of the store at the start failed. The page
      shows a new build, and does not know what the device has.
    - `conflict`: the epoch that the last conflict started. An error of a save
      before it changes nothing: the page took the stored build, or saved all
      its build again.
    - `error`: the message about the last failed save, until a save works.
    - `newer`: the stored build comes from a newer version of the app. The
      page does not write over it.

  The page can find a text that it cannot read at a restore, or at a conflict
  (when the read at the start failed). At a restore, it shows a new build. At
  a conflict, it keeps its build, and saves it on the text.

  A LiveView changes the build only with `put_build/2`. When a build comes
  from the device (a restore, a conflict, or a different tab), the protocol
  calls `build_changed(socket)` of the LiveView, if it has one, before the
  next render.

  The notices of the protocol are in the language of the page.
  """
  use Gettext, backend: DIY.Gettext
  import Phoenix.Component, only: [assign: 3]

  alias DIY.Build
  alias Phoenix.LiveView

  # The largest text of a build that the page takes from the device.
  @max_text 512 * 1024

  @doc false
  def on_mount(:default, _params, _session, socket) do
    device = %{
      restoring: true,
      base: "",
      epoch: new_epoch(),
      saved: nil,
      backup: false,
      unreadable: nil,
      read_failed: false,
      conflict: 0,
      error: nil,
      newer: false
    }

    socket = socket |> assign(:build, nil) |> assign(:device, device)
    {:cont, LiveView.attach_hook(socket, :device, :handle_event, &handle_event/3)}
  end

  defp new_epoch, do: System.unique_integer([:positive, :monotonic])

  @doc """
  Shows the new build, and sends it to the device (Edit of the model). The
  next save comes from this build.
  """
  def put_build(%{assigns: %{device: %{newer: true}}} = socket, %Build{}) do
    LiveView.put_flash(socket, :error, newer())
  end

  def put_build(socket, %Build{} = build) do
    device = socket.assigns.device
    text = Build.to_json(build)

    if byte_size(text) > @max_text do
      LiveView.put_flash(
        socket,
        :error,
        gettext("The build is too large for this device. Remove some items.")
      )
    else
      save(socket, build, text, device)
    end
  end

  defp save(socket, build, text, device) do
    socket
    |> assign(:build, build)
    |> assign(:device, %{device | base: build.stamp, backup: false})
    |> LiveView.push_event("device:save", %{
      text: text,
      base: device.base,
      epoch: device.epoch,
      backup: device.backup
    })
  end

  defp newer,
    do:
      gettext(
        "The build on this device comes from a newer version of the app. Load the page again."
      )

  @doc "True when the device has the build of the page."
  def saved?(%{build: %Build{stamp: stamp}, device: %{saved: stamp}}), do: true
  def saved?(_assigns), do: false

  @doc false
  # Restore: only the first one, for a LiveView that waits. A restore with no
  # text at all is not an empty store: the page cannot read it. failed: the
  # hook did not read the store.
  def handle_event("device:restore", %{"stamp" => stamp} = params, socket)
      when is_binary(stamp) do
    if socket.assigns.device.restoring do
      device = %{socket.assigns.device | restoring: false}
      stored = params |> Map.get("text", :none) |> read()
      socket = socket |> assign(:device, device) |> take(stored, stamp)
      failed = params["failed"] == true
      {:halt, assign(socket, :device, %{socket.assigns.device | read_failed: failed})}
    else
      {:halt, socket}
    end
  end

  # A save: the store has the build of the page now, not an unreadable text.
  # copy: the hook kept a copy that the page did not ask for. The read of
  # the store failed before, so the page did not tell the user.
  def handle_event("device:saved", %{"stamp" => stamp} = params, socket) when is_binary(stamp) do
    device = %{socket.assigns.device | saved: stamp, unreadable: nil, read_failed: false}
    socket = socket |> assign(:device, device) |> clear_error()
    {:halt, if(params["copy"] == true, do: tell_copy(socket), else: socket)}
  end

  # A conflict: the store does not have the base of the save.
  def handle_event(
        "device:conflict",
        %{"text" => text, "stamp" => stamp, "epoch" => epoch},
        socket
      )
      when is_binary(stamp) and is_integer(epoch) do
    device = socket.assigns.device

    if epoch == device.epoch and not device.restoring do
      epoch = new_epoch()
      socket = assign(socket, :device, %{device | epoch: epoch, conflict: epoch})
      {:halt, conflict(socket, read(text), stamp)}
    else
      {:halt, socket}
    end
  end

  # A write of a different tab: a newer build shows at once.
  def handle_event("device:changed", %{"text" => text, "stamp" => stamp}, socket)
      when is_binary(stamp) do
    with false <- socket.assigns.device.restoring,
         {:ok, %Build{revision: revision}} = stored <- read(text),
         true <- revision > socket.assigns.build.revision do
      device = %{socket.assigns.device | epoch: new_epoch()}
      {:halt, socket |> assign(:device, device) |> take(stored, stamp)}
    else
      _ -> {:halt, socket}
    end
  end

  # A failed save: keep the build. stamp is the base of that save: the next
  # save comes from the same stored build, and has all the build. If the
  # store still has a text that the page cannot read, the next save keeps a
  # copy of it. For an error of an old epoch, only tell the user: the save
  # was before a reconnect, or before a build of a different tab. An error of
  # a save before a conflict changes nothing (`conflict` in the moduledoc).
  def handle_event(
        "device:error",
        %{"error" => error, "stamp" => stamp, "epoch" => epoch},
        socket
      )
      when is_binary(error) and is_binary(stamp) and is_integer(epoch) do
    device = socket.assigns.device

    cond do
      epoch == device.epoch and not device.restoring ->
        backup = device.backup or stamp == device.unreadable
        device = %{device | base: stamp, epoch: new_epoch(), backup: backup}
        {:halt, socket |> assign(:device, device) |> tell_error(error)}

      epoch < device.conflict ->
        {:halt, socket}

      true ->
        {:halt, tell_error(socket, error)}
    end
  end

  def handle_event("device:" <> _event, _params, socket), do: {:halt, socket}
  def handle_event(_event, _params, socket), do: {:cont, socket}

  # What the device has: {:ok, build}, :empty, :newer (a build of a newer
  # version of the app), or :unreadable (all other values).
  defp read(nil), do: :empty

  defp read(text) when is_binary(text) and byte_size(text) <= @max_text do
    current = Build.version()

    case Build.from_json(text) do
      {:ok, build} -> {:ok, build}
      {:error, {:version, version}} when version > current -> :newer
      {:error, _reason} -> :unreadable
    end
  end

  defp read(_value), do: :unreadable

  defp tell_error(socket, error) do
    text = gettext("This device did not save the build: %{error}", error: error)

    socket
    |> assign(:device, %{socket.assigns.device | error: text})
    |> LiveView.put_flash(:error, text)
  end

  # The message about a failed save goes. A different error stays.
  defp clear_error(%{assigns: %{device: device, flash: flash}} = socket) do
    shows? = Phoenix.Flash.get(flash, :error) == device.error
    socket = assign(socket, :device, %{device | error: nil})
    if shows?, do: LiveView.clear_flash(socket, :error), else: socket
  end

  # The store is empty (the user removed the data of the site): save the
  # build again on it.
  defp conflict(socket, :empty, stamp) do
    socket
    |> assign(:device, %{socket.assigns.device | base: stamp})
    |> put_build(socket.assigns.build)
  end

  # A text that the page cannot read has no build to show. So the page keeps
  # its build, and saves it again on the text, with a copy of the text.
  defp conflict(socket, :unreadable, stamp) do
    device = %{
      socket.assigns.device
      | base: stamp,
        backup: true,
        unreadable: stamp,
        read_failed: false
    }

    socket |> assign(:device, device) |> tell_copy() |> put_build(socket.assigns.build)
  end

  defp conflict(socket, :newer, stamp), do: take(socket, :newer, stamp)

  # The page did not know this build: a different tab wrote it, or the read at
  # the start failed.
  defp conflict(socket, stored, stamp) do
    text =
      if socket.assigns.device.read_failed do
        gettext(
          "The first read of the build on this device failed. This page shows that build now, without your new changes."
        )
      else
        gettext("A different tab changed this build. This page shows that build now.")
      end

    socket |> take(stored, stamp) |> clear_error() |> LiveView.put_flash(:info, text)
  end

  defp tell_copy(socket) do
    LiveView.put_flash(
      socket,
      :info,
      gettext(
        "The page cannot read the old build on this device. It keeps a copy of that build in Settings, and saves this one."
      )
    )
  end

  # Shows what the device has. A text that the page cannot read gives a new
  # build: the next save keeps a copy of the text, and writes over it. A
  # build of a newer version stops the saves.
  defp take(socket, stored, stamp) do
    device = %{
      socket.assigns.device
      | base: stamp,
        saved: stamp,
        backup: false,
        unreadable: nil,
        read_failed: false
    }

    socket |> take_build(stored, device) |> changed()
  end

  defp changed(%{view: view} = socket) do
    if function_exported?(view, :build_changed, 1), do: view.build_changed(socket), else: socket
  end

  defp take_build(socket, {:ok, build}, device) do
    socket |> assign(:device, %{device | newer: false}) |> assign(:build, build)
  end

  defp take_build(socket, :empty, device) do
    socket |> assign(:device, device) |> assign(:build, Build.new())
  end

  defp take_build(socket, :newer, device) do
    socket
    |> assign(:device, %{device | newer: true})
    |> assign(:build, Build.new())
    |> LiveView.put_flash(:error, newer())
  end

  defp take_build(socket, :unreadable, device) do
    socket
    |> assign(:device, %{device | backup: true, unreadable: device.base})
    |> assign(:build, Build.new())
    |> LiveView.put_flash(
      :info,
      gettext(
        "The page cannot read the build on this device. It starts a new build, and keeps a copy of the old one in Settings."
      )
    )
  end
end
