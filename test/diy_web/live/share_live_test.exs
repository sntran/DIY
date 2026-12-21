defmodule DIYWeb.ShareLiveTest do
  # The test of the log changes the level of the log: no test runs at the
  # same time.
  use DIYWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ExUnit.CaptureLog

  alias DIY.{Build, House, Share, Stubs}

  # The DATA of the link of a house that a link can carry.
  defp encode!(build, summary, opts \\ []) do
    {:ok, data} = Share.encode(build, summary, opts)
    data
  end

  setup do
    Stubs.weather()
    Stubs.market()
    :ok
  end

  defp restore(view, build) do
    payload =
      if build,
        do: %{"text" => Build.to_json(build), "stamp" => build.stamp},
        else: %{"text" => nil, "stamp" => ""}

    render_hook(view, "device:restore", payload)
  end

  defp house(size \\ 1800) do
    {house, rooms, items} =
      House.preset(%{size: size, year: 2005, floors: 2, heat: "gas", lot: nil})

    {:ok, build} = Build.choose_door(Build.new(), "my_house")
    {:ok, build} = Build.set_zip(build, "75070")
    Build.put_house(build, house, rooms, items)
  end

  defp build(view), do: :sys.get_state(view.pid).socket.assigns.build

  defp summary, do: Share.summary(Enum.map(1..12, &(1000 + 10 * &1)), 1500, "en")

  # The link of a shared house of 2,400 sq ft.
  defp link_data(opts \\ []), do: encode!(house(2400), summary(), opts)

  describe "the sheet of the share" do
    test "the page House shares the house of today, with its numbers", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/")
      restore(view, house())
      settle(view)

      view |> element("#share-open") |> render_click()
      assert_patch(view, ~p"/?sheet=share")
      assert has_element?(view, "#share-sheet")

      bill = :sys.get_state(view.pid).socket.assigns.bill
      kwh = DIYWeb.Format.kwh(Enum.sum(Enum.map(bill.months, &round(&1.kwh))))
      assert render(view) =~ kwh
      assert has_element?(view, "#share-sheet li", "ZIP code 75070")

      url = view |> element("#share-link") |> render() |> attr("value")
      assert url =~ ~r"\Ahttp://www.example.com/s/1[A-Za-z0-9_-]+\z"
      assert has_element?(view, ~s(#share-button[data-path="#{url}"]))
      assert has_element?(view, ~s(#share-sheet img[src$="/picture.png"]))

      # The link gives the house of the page.
      "http://www.example.com/s/" <> data = url
      {:ok, shared, s} = Share.decode(data)
      assert shared.house == build(view).house
      assert shared.zip == "75070"
      assert s.cost == round(bill.cost)

      # The link has the items with the most kWh, with their cost at the
      # price of the page, for the labels of the picture.
      assigns = :sys.get_state(view.pid).socket.assigns
      assert [first | _] = s.items
      assert length(s.items) == 6
      assert s.items == Enum.sort_by(s.items, &(-&1.kwh))
      item = Enum.find(shared.items, &(&1.id == first.id))
      year = assigns.estimate.items[item.id].year
      assert first.kwh == round(year)
      assert first.cost == round(DIYWeb.Format.cost(year, assigns.price.cents))
    end

    test "with a night at 0 cents, the labels give the cost of the hours when the items run", %{
      conn: conn
    } do
      build = house()
      driveway = Enum.find(build.rooms, &(&1.name == "Driveway")).id
      {:ok, build, car} = Build.add_item(build, driveway, "ev")

      {:ok, build} =
        Build.update_item(build, car, %{"miles" => 40, "charger" => "l1", "when" => "night"})

      build =
        Build.set_power(build, %{build.power | night_cents: 0.0, night_from: 21, night_to: 9})

      {:ok, build} = Build.set_price(build, 35.4)

      {:ok, view, _html} = live(conn, ~p"/?sheet=share")
      restore(view, build)
      settle(view)

      url = view |> element("#share-link") |> render() |> attr("value")
      "http://www.example.com/s/" <> data = url
      {:ok, _shared, s} = Share.decode(data)

      # The car charges in the hours at 0 cents: its label costs nothing. The
      # fridge runs at all hours: it costs less than at the price of the
      # day.
      assert %{cost: 0, kwh: kwh} = Enum.find(s.items, &(&1.id == car))
      assert kwh > 4000
      fridge = Enum.find(build.items, &(&1.type == "fridge")).id
      assert %{cost: cost, kwh: kwh} = Enum.find(s.items, &(&1.id == fridge))
      assert cost > 0 and cost < kwh * 0.354
    end

    test "the box of the ZIP code takes it out of the link", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/?sheet=share")
      restore(view, house())
      settle(view)

      view |> form("#share-zip", %{"zip" => "false"}) |> render_change()
      refute has_element?(view, "#share-sheet li", "ZIP code")
      url = view |> element("#share-link") |> render() |> attr("value")
      "http://www.example.com/s/" <> data = url
      assert {:ok, %{zip: nil}, _s} = Share.decode(data)

      view |> form("#share-zip", %{"zip" => "true"}) |> render_change()
      assert has_element?(view, "#share-sheet li", "ZIP code 75070")
    end

    test "the box of the rooms gives a link with only the outside", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/?sheet=share")
      restore(view, house())
      settle(view)

      assert has_element?(view, "#share-inside input[type=checkbox][checked]")
      refute has_element?(view, "#share-outside-note")

      "http://www.example.com/s/" <> data =
        view |> element("#share-link") |> render() |> attr("value")

      assert {:ok, _build, %{inside: true}} = Share.decode(data)

      view |> form("#share-inside", %{"inside" => "false"}) |> render_change()
      assert has_element?(view, "#share-outside-note", "Start from this house")

      "http://www.example.com/s/" <> data =
        view |> element("#share-link") |> render() |> attr("value")

      assert {:ok, shared, %{inside: false}} = Share.decode(data)
      # The link still carries the rooms.
      assert length(shared.rooms) == length(build(view).rooms)

      view |> form("#share-inside", %{"inside" => "true"}) |> render_change()
      refute has_element?(view, "#share-outside-note")
    end

    test "a house that is too large for a link has no link", %{conn: conn} do
      build = house()
      kitchen = Enum.find(build.rooms, &(&1.name == "Kitchen")).id

      build =
        Enum.reduce(1..(151 - length(build.items)), build, fn _i, b ->
          {:ok, b, _id} = Build.add_item(b, kitchen, "fridge")
          b
        end)

      {:ok, view, _html} = live(conn, ~p"/?sheet=share")
      restore(view, build)
      settle(view)
      assert has_element?(view, "#share-too-large", "150 items")
      refute has_element?(view, "#share-button")
      refute has_element?(view, "#share-sheet img")
    end

    test "a house with no bill yet has no share", %{conn: conn} do
      Stubs.weather(:down)
      {:ok, view, _html} = live(conn, ~p"/?sheet=share")
      restore(view, house())
      settle(view)
      refute has_element?(view, "#share-open")
      refute has_element?(view, "#share-sheet")
    end
  end

  describe "a short link with an error of the storage" do
    # These tests have no connection of the sandbox: each statement fails.
    @describetag :capture_log

    test "the page and the picture tell the error, and the sheet keeps the long link",
         %{conn: conn} do
      id = "2" <> String.duplicate("A", 16)
      {:ok, _view, html} = live(conn, ~p"/s/#{id}")
      assert html =~ "The app cannot open short links now."
      assert build_conn() |> get(~p"/s/#{id}/picture.png") |> response(404)

      {:ok, view, _html} = live(build_conn(), ~p"/?sheet=share")
      restore(view, house())
      settle(view)
      long = view |> element("#share-link") |> render() |> attr("value")

      view |> element("#share-short") |> render_click()
      assert has_element?(view, "#share-short-error", "Share the long link.")
      assert long == view |> element("#share-link") |> render() |> attr("value")
    end
  end

  describe "a short link" do
    @describetag :db

    test "the sheet makes a short link, and the short link gives the house", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/?sheet=share")
      restore(view, house())
      settle(view)

      long = view |> element("#share-link") |> render() |> attr("value")
      assert has_element?(view, "#share-short", "Make a short link")
      refute has_element?(view, "#share-short-note")
      assert render(view) =~ "the app keeps no copy"

      view |> element("#share-short") |> render_click()
      url = view |> element("#share-link") |> render() |> attr("value")
      assert url =~ ~r"\Ahttp://www.example.com/s/2[0-9A-Za-z]{16}\z"
      assert has_element?(view, ~s(#share-button[data-path="#{url}"]))
      assert has_element?(view, "#share-short-note", "only the link has")
      refute has_element?(view, "#share-short")
      refute render(view) =~ "the app keeps no copy"

      # The same DATA gives the same short link: the table keeps one row.
      render_hook(view, "share_short", %{})
      assert url == view |> element("#share-link") |> render() |> attr("value")
      assert DIY.Repo.aggregate(DIY.Links.Link, :count) == 1

      # The page and the picture of the short link are those of the long
      # link.
      "http://www.example.com/s/" <> id = url
      "http://www.example.com/s/" <> data = long
      html = conn |> get(~p"/s/#{id}") |> html_response(200)
      assert html =~ ~s(<meta property="og:url" content="http://www.example.com/s/#{id}")
      assert html =~ ~s(content="http://www.example.com/s/#{id}/picture.png")
      assert html =~ "A house of 1,800 sq ft in 75070"

      short = build_conn() |> get(~p"/s/#{id}/picture.png")
      assert short.status == 200
      # A short link ends, so a cache keeps its picture for one day only.
      assert get_resp_header(short, "cache-control") == ["public, max-age=86400"]
      assert short.resp_body == response(build_conn() |> get(~p"/s/#{data}/picture.png"), 200)

      {:ok, shared, _html} = live(build_conn(), ~p"/s/#{id}")
      restore(shared, nil)
      assert has_element?(shared, "#adopt")

      # A new box of the ZIP code is a new house for a link: the long link
      # comes back, with the button.
      view |> form("#share-zip", %{"zip" => "false"}) |> render_change()
      refute has_element?(view, "#share-short-note")
      assert has_element?(view, "#share-short")
    end

    test "a short link that is not there, or that ended", %{conn: conn} do
      id = "2" <> String.duplicate("A", 16)
      {:ok, view, html} = live(conn, ~p"/s/#{id}")
      assert html =~ "This link has no house"
      assert has_element?(view, "#shared-gone", "one year after its last visit")
      assert build_conn() |> get(~p"/s/#{id}/picture.png") |> response(404)
    end

    test "an address makes 20 short links a day at most", %{conn: conn} do
      # The address of the tests (the WebSocket) already made 20 links
      # today.
      key = DIYWeb.Address.key({127, 0, 0, 1})
      day = Date.to_gregorian_days(Date.utc_today())
      :ets.insert(DIY.Links.Guard, {{:count, key, day}, 20})

      {:ok, view, _html} = live(conn, ~p"/?sheet=share")
      restore(view, house())
      settle(view)

      view |> element("#share-short") |> render_click()
      assert has_element?(view, "#share-short-error", "Share the long link.")
      assert DIY.Repo.aggregate(DIY.Links.Link, :count) == 0
      assert :ets.lookup(DIY.Links.Guard, {:count, key, day}) == [{{:count, key, day}, 20}]

      # One link fewer: the page makes the link.
      :ets.insert(DIY.Links.Guard, {{:count, key, day}, 19})
      view |> element("#share-short") |> render_click()
      assert DIY.Repo.aggregate(DIY.Links.Link, :count) == 1
    end

    test "a page makes 20 short links at most", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/?sheet=share")
      restore(view, house())
      settle(view)

      links = Map.new(1..20, &{"1#{&1}", "2#{String.duplicate("A", 15)}#{rem(&1, 10)}"})

      :sys.replace_state(view.pid, fn state ->
        put_in(state.socket.assigns.share_links, links)
      end)

      view |> element("#share-short") |> render_click()
      assert has_element?(view, "#share-short-error", "Share the long link.")
      assert DIY.Repo.aggregate(DIY.Links.Link, :count) == 0

      # With no sheet, the event does nothing.
      {:ok, front, _html} = live(build_conn(), ~p"/")
      restore(front, house())
      render_hook(front, "share_short", %{})
      refute has_element?(front, "#share-link")
    end
  end

  describe "the page of a link" do
    test "the server gives the tags of the preview, in the language of the link", %{conn: conn} do
      data = link_data()
      html = conn |> get(~p"/s/#{data}") |> html_response(200)

      assert html =~
               ~s(<meta property="og:title" content="A house of 2,400 sq ft in 75070: 12,780 kWh a year")

      assert html =~
               ~s(<meta property="og:image" content="http://www.example.com/s/#{data}/picture.png")

      assert html =~ ~s(<meta property="og:url" content="http://www.example.com/s/#{data}")
      assert html =~ ~s(<meta name="twitter:card" content="summary_large_image")
      assert html =~ "$1,500 for the electricity of a year."
      assert html =~ "<title"
      assert html =~ "A shared house"
      # The page shows the house before the build of the device loads.
      assert html =~ "12,780 kWh"

      # A page in Vietnamese for a link in English. The page is in its own
      # language. The tags of the preview are in the language of the link.
      html =
        conn |> put_req_cookie("diy_language", "vi") |> get(~p"/s/#{data}") |> html_response(200)

      assert html =~ "Nhà 2,400 ft² ở 75070: 12,780 kWh mỗi năm</p>"
      assert html =~ ~s(<meta property="og:title" content="A house of 2,400 sq ft)

      vi = encode!(house(2400), %{summary() | cost: nil, locale: "vi"})
      html = conn |> get(~p"/s/#{vi}") |> html_response(200)
      assert html =~ ~s(content="Nhà 2,400 ft² ở 75070: 12,780 kWh mỗi năm")
      assert html =~ ~s(<meta name="description" content="Small Steps Home cho thấy)
    end

    test "the page shows the rooms of each floor, and changes nothing", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/s/#{link_data()}")
      # The server gives the scene before the build of the device loads.
      assert html =~ ~s(id="shared-scene")
      assert has_element?(view, "#shared-inside h2", "Inside")
      assert has_element?(view, "#shared-scene[data-readonly][phx-hook=Scene]")
      assert has_element?(view, "#shared-scene [data-picked][role=status]")
      assert has_element?(view, "#shared-scene button[data-level=ground]", "Floor 1")
      assert has_element?(view, "#shared-scene button[data-level=f2]", "Floor 2")

      facts = view |> element("#shared-scene") |> render() |> attr("data-scene") |> decode_attr()
      assert facts["kind"] == "house"
      assert Enum.any?(facts["rooms"], &(&1["name"] == "Kitchen"))
      assert Enum.any?(facts["items"], &(&1["id"] != nil))

      # The scene does not hold the device: the house of the device stays.
      restore(view, house())
      assert has_element?(view, "#shared-scene")
      assert build(view).house == house().house
    end

    test "a link with only the outside has no scene; an older link has it", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/s/#{link_data()}")
      assert has_element?(view, "#shared-scene")

      outside = encode!(house(2400), %{summary() | inside: false})
      {:ok, view, html} = live(build_conn(), ~p"/s/#{outside}")
      refute html =~ "shared-scene"
      refute has_element?(view, "#shared-inside")
      assert has_element?(view, "#adopt")
    end

    test "a page with no link has no tags of a preview", %{conn: conn} do
      refute conn |> get(~p"/") |> html_response(200) =~ "og:title"
    end

    test "start from this house on a device with no house", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/s/#{link_data()}")
      assert has_element?(view, "#adopt[disabled]")
      refute has_element?(view, "nav a[href='/inside']")
      restore(view, nil)
      refute has_element?(view, "#adopt[disabled]")
      assert has_element?(view, ~s(#shared-months li[aria-label="January: 1,010 kWh"]))

      view |> element("#adopt") |> render_click()
      assert_patch(view, ~p"/")
      assert render(view) =~ "This house is your house now."
      assert build(view).house.size == 2400
      assert build(view).zip == "75070"
      assert_push_event(view, "device:save", _payload)
    end

    test "start from this house on a device with a house asks first", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/s/#{link_data()}")
      restore(view, house(1800))

      view |> element("#adopt") |> render_click()
      assert has_element?(view, "#adopt-confirm", "takes the place of your house")
      assert has_element?(view, ~s(#adopt-confirm a[href="/settings"]))
      assert build(view).house == house().house

      view |> element("#adopt-cancel") |> render_click()
      refute has_element?(view, "#adopt-confirm")
      assert has_element?(view, "#adopt")

      view |> element("#adopt") |> render_click()
      view |> element("#adopt-sure") |> render_click()
      assert_patch(view, ~p"/")
      assert build(view).house.size == 2400
    end

    test "a link with no ZIP code starts at the ZIP code", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/s/#{link_data(zip: false)}")
      restore(view, nil)
      view |> element("#adopt") |> render_click()
      assert build(view).zip == nil
      assert has_element?(view, "#zip-form")
    end

    test "a bad link shows that it has no house", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/s/1abc")
      assert html =~ "This link has no house"
      assert has_element?(view, ~s(#shared-start[href="/"]))
      refute html =~ "og:title"
      restore(view, nil)
      render_click(view, "adopt", %{})
      assert build(view).house == nil
    end

    test "a different page after a link has no tags of the link", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/s/#{link_data()}")
      restore(view, house())
      render_patch(view, ~p"/settings")
      assert :sys.get_state(view.pid).socket.assigns.meta == nil
      assert page_title(view) == "Small Steps Home"
    end
  end

  describe "the log" do
    test "a request for a link writes no line with the house" do
      data = link_data()
      assert DIYWeb.Endpoint.log_level(%Plug.Conn{path_info: ["s", data]}) == false
      assert DIYWeb.Endpoint.log_level(%Plug.Conn{path_info: ["settings"]}) == :info

      # The links of the emails of the accounts have a token.
      assert DIYWeb.Endpoint.log_level(%Plug.Conn{path_info: ["users", "log-in", "abc"]}) ==
               false

      assert DIYWeb.Endpoint.log_level(%Plug.Conn{
               path_info: ["users", "settings", "confirm-email", "abc"]
             }) == false

      assert DIYWeb.Endpoint.log_level(%Plug.Conn{path_info: ["users", "log-in"]}) == :info
      assert DIYWeb.Endpoint.log_level(%Plug.Conn{path_info: []}) == :info

      level = Logger.level()
      Logger.configure(level: :debug)

      try do
        log =
          capture_log([level: :debug], fn ->
            build_conn() |> get(~p"/s/#{data}") |> html_response(200)
            build_conn() |> get(~p"/s/#{data}/picture.png") |> response(200)
            build_conn() |> get(~p"/settings") |> html_response(200)
            # The mount of the LiveView logs its parameters.
            {:ok, view, _html} = live(build_conn(), ~p"/s/#{data}")
            render(view)
          end)

        refute log =~ data
        assert log =~ "GET /settings"
        assert log =~ ~s("data" => "[FILTERED]")
      after
        Logger.configure(level: level)
      end
    end
  end

  defp attr(html, name) do
    [_, value] = Regex.run(~r/#{name}="([^"]*)"/, html)
    value
  end

  # The JSON of an attribute of the HTML.
  defp decode_attr(text), do: text |> html_unescape() |> Jason.decode!()

  defp html_unescape(text),
    do:
      text
      |> String.replace("&quot;", "\"")
      |> String.replace("&#39;", "'")
      |> String.replace("&lt;", "<")
      |> String.replace("&gt;", ">")
      |> String.replace("&amp;", "&")
end
