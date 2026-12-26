defmodule DIY.Stubs do
  @moduledoc """
  The answers of the services for the tests (`DIY.Network`). NASA
  POWER gives a real answer for Plano, Texas (2016 to 2025). Power to
  Choose gives a real answer for the ZIP code 75070 (October 2026).
  Open-Meteo gives the sky of a point near Plano (`open_meteo/1`). The
  cloud of Pecron is a fake with one station (`pecron/0`). Cloudflare
  Email Service gives each email to the test (`email/0`). Each function
  also takes a status, a body, `:down` (no answer) or a handler.
  """

  use Web, only: [Request, Response, await: 1]
  alias DIY.Network

  @weather "power.larc.nasa.gov"
  @market "api.powertochoose.org"
  @sky "api.open-meteo.com"
  @pecron "app.pecron.com"
  @email "api.cloudflare.com"

  @fixtures Path.expand("../fixtures", __DIR__)

  def power, do: @fixtures |> Path.join("power_plano.json") |> File.read!() |> JSON.decode!()
  def ptc, do: @fixtures |> Path.join("ptc_75070.json") |> File.read!() |> JSON.decode!()

  defmodule Exit do
    @moduledoc "A value that stops the process that makes its JSON."
    defstruct []

    defimpl JSON.Encoder do
      def encode(_value, _encoder), do: exit(:boom)
    end
  end

  @doc "The weather service answers with the weather of Plano."
  def weather(answer \\ :ok)

  def weather(:ok), do: weather(power())
  def weather(:down), do: weather(Network.down())
  def weather(status) when is_integer(status), do: weather(Network.status(status))
  def weather(handler) when is_function(handler), do: Network.stub(@weather, handler)
  def weather(body), do: weather(Network.json(body))

  @doc "Power to Choose answers with the plans of 75070."
  def market(answer \\ :ok)

  def market(:ok), do: market(ptc())
  def market(:down), do: market(Network.down())
  def market(status) when is_integer(status), do: market(Network.status(status))
  def market(handler) when is_function(handler), do: Network.stub(@market, handler)
  def market(body), do: market(Network.json(body))

  @doc """
  An answer of Open-Meteo for a point near Plano, Texas (UTC − 5 hours).
  Its sunrise and its sunset make `time` at the moment `at`. `time` is
  `"day"`, `"sunset"`, `"dawn"` (near the sunrise) or `"night"`. It can
  also be `"polar"` or `"polar_day"`. In a polar night, the sunrise and
  the sunset are the same time. In a polar day, the sunset is 24 hours
  after the sunrise. `code` is the code of the weather.
  """
  def open_meteo(opts \\ []) do
    at = Keyword.get(opts, :at, DateTime.utc_now())
    local = at |> DateTime.to_naive() |> NaiveDateTime.add(-18_000)

    hm =
      &(local
        |> NaiveDateTime.add(&1, :minute)
        |> NaiveDateTime.to_iso8601()
        |> binary_part(0, 16))

    {rise, set} =
      case Keyword.get(opts, :time, "day") do
        "day" ->
          {hm.(-240), hm.(240)}

        "sunset" ->
          {hm.(-600), hm.(10)}

        "dawn" ->
          {hm.(10), hm.(600)}

        "night" ->
          {hm.(180), hm.(780)}

        "polar" ->
          {binary_part(hm.(0), 0, 10) <> "T00:00", binary_part(hm.(0), 0, 10) <> "T00:00"}

        "polar_day" ->
          {binary_part(hm.(0), 0, 10) <> "T00:00", binary_part(hm.(1440), 0, 10) <> "T00:00"}
      end

    %{
      "latitude" => 33.241005,
      "longitude" => -96.735214,
      "utc_offset_seconds" => -18_000,
      "timezone" => "America/Chicago",
      "current" => %{
        "time" => hm.(0),
        "interval" => 900,
        "weather_code" => Keyword.get(opts, :code, 0),
        "temperature_2m" => 59.1,
        "is_day" => if(Keyword.get(opts, :time, "day") in ~w(night polar), do: 0, else: 1)
      },
      "daily" => %{"time" => [binary_part(hm.(0), 0, 10)], "sunrise" => [rise], "sunset" => [set]}
    }
  end

  @doc "Open-Meteo answers with the sky of Plano: a clear day."
  def sky(answer \\ :ok)

  def sky(:ok), do: sky(open_meteo())
  def sky(:down), do: sky(Network.down())
  def sky(status) when is_integer(status), do: sky(Network.status(status))
  def sky(handler) when is_function(handler), do: Network.stub(@sky, handler)
  def sky(body), do: sky(Network.json(body))

  @doc """
  The cloud of Pecron: an E3800LFP in the account of the token
  `phk_walk`. A control changes its outlets. A different token gets 401.
  """
  def pecron do
    {:ok, outlets} =
      Agent.start_link(fn -> %{"ac_switch_hm" => true, "dc_switch_hm" => false} end)

    pecron(fn request ->
      case {request.method, Network.header(request, "authorization")} do
        {"GET", "Bearer phk_walk"} ->
          state =
            Map.merge(Agent.get(outlets, & &1), %{
              "battery_percentage" => 82,
              "total_input_power" => 0,
              "total_output_power" => 350
            })

          station = %{
            "id" => "dev_1",
            "name" => "Backup battery",
            "model" => "E3800LFP",
            "online" => true,
            "state" => state
          }

          Response.json(%{"devices" => [station]})

        {"POST", "Bearer phk_walk"} ->
          %{"properties" => [%{"code" => code, "value" => value}]} = await(Request.json(request))
          Agent.update(outlets, &Map.put(&1, code, value))
          Response.json(%{"ok" => true})

        _request ->
          Response.new("", status: 401)
      end
    end)
  end

  @doc """
  Cloudflare Email Service sends each email (`DIY.Mailer`): the test gets
  `{:email, email}`, with the JSON of the email.
  """
  def email do
    test = self()

    email(fn request ->
      send(test, {:email, await(Request.json(request))})
      Response.json(%{"success" => true, "result" => %{}})
    end)
  end

  @doc "Cloudflare Email Service, with a handler."
  def email(handler), do: Network.stub(@email, handler)

  @doc "The cloud of Pecron, with a handler."
  def pecron(handler), do: Network.stub(@pecron, handler)
end
