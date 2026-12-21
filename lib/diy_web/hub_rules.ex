defmodule DIYWeb.HubRules do
  @moduledoc """
  The rules of the stations of a home hub (`tools/diy-hub/rules.go`), as
  the screen Automation of an F5000LFP shows them: if all the conditions
  of a rule hold, then all its tasks. A station has at most four rules, as
  on its screen. The hub checks them after each read of the station, each
  few seconds; the station checks its own rules once a minute.

  This module reads the rules from the state of the hub, makes the view of
  the rules of a station (`view/2`), and does the events of the screen
  (`handle_event/3`). The markup is in `DIYWeb.StationControls`. The page
  sends all the rules of the hub with each change: the hook seals them
  (`maker:hub_rules`), and adds the time zone of the browser to a rule
  with no time zone.
  """
  import Phoenix.Component, only: [assign: 2]

  alias DIYWeb.{Format, MakerLink}
  alias Phoenix.LiveView

  # The numbers that a condition can look at: {when, name, unit}.
  @numbers [
    {"battery", "Battery level", "%"},
    {"output", "Power out", "W"},
    {"ac_out", "AC power out", "W"},
    {"dc_out", "DC power out", "W"},
    {"input", "Power in", "W"},
    {"solar", "Solar in", "W"},
    {"grid", "Grid in", "W"}
  ]
  @whens Enum.map(@numbers, &elem(&1, 0))
  @days ~w(Sun Mon Tue Wed Thu Fri Sat)
  # The most rules of a hub, of a station, and conditions or tasks of a
  # rule, and the longest wait.
  @max_rules 24
  @per_station 4
  @max_parts 4
  @max_for 3600

  @doc "The numbers that a condition can look at: `{when, name, unit}`."
  def numbers, do: @numbers

  @doc "The short names of the days, from Sunday (0)."
  def days, do: @days

  @doc "The most rules of a station."
  def per_station, do: @per_station

  @doc """
  The tasks that a rule can do, for the select of the form: `{value,
  text}`. The value is the part and its value, for example `charge:20`.
  """
  def tasks do
    [{"ac:1", "AC on"}, {"ac:0", "AC off"}, {"dc:1", "DC on"}, {"dc:0", "DC off"}] ++
      for(speed <- 0..100//10, do: {"charge:#{speed}", "AC charging speed #{speed}%"})
  end

  @doc "The rules of a state of a hub. A rule that the page cannot read is not a rule."
  def read(rules) when is_list(rules) do
    for rule <- Enum.take(rules, @max_rules), rule = read_rule(rule), rule != nil, do: rule
  end

  def read(_rules), do: []

  defp read_rule(%{"if" => conditions, "then" => tasks} = r)
       when is_list(conditions) and is_list(tasks) do
    rule = %{
      id: r["id"],
      key: r["key"],
      on: r["on"] == true,
      conditions: Enum.map(conditions, &read_condition/1),
      tasks: Enum.map(tasks, &read_task/1),
      for: r["for"] || 0,
      tz: r["tz"]
    }

    if valid?(rule), do: rule
  end

  defp read_rule(_rule), do: nil

  defp read_condition(%{"when" => "time"} = c),
    do: %{number: "time", at: c["at"], days: c["days"] || []}

  defp read_condition(%{} = c),
    do: %{number: c["when"], min: bound(c["min"]), max: bound(c["max"])}

  defp read_condition(_c), do: %{number: nil}

  defp read_task(%{} = t), do: %{part: t["part"], value: t["value"]}
  defp read_task(_t), do: %{part: nil, value: nil}

  defp bound(value) when is_number(value), do: value
  defp bound(_value), do: nil

  defp valid?(rule) do
    id?(rule.id) and id?(rule.key) and rule.conditions != [] and
      length(rule.conditions) <= @max_parts and rule.tasks != [] and
      length(rule.tasks) <= @max_parts and Enum.all?(rule.conditions, &condition?/1) and
      Enum.all?(rule.tasks, &task?(&1.part, &1.value)) and
      length(Enum.uniq_by(rule.tasks, & &1.part)) == length(rule.tasks) and
      is_integer(rule.for) and rule.for >= 0 and rule.for <= @max_for and
      (rule.tz == nil or (is_binary(rule.tz) and byte_size(rule.tz) <= 64))
  end

  defp id?(id), do: is_binary(id) and id =~ ~r/\A[A-Za-z0-9_-]{1,32}\z/

  defp condition?(%{number: "time", at: at, days: days}),
    do: time?(at) and is_list(days) and length(days) <= 7 and Enum.all?(days, &(&1 in 0..6))

  defp condition?(%{number: number, min: min, max: max}) when number in @whens,
    do: (min != nil or max != nil) and (min == nil or max == nil or min < max)

  defp condition?(_c), do: false

  defp time?(at), do: is_binary(at) and at =~ ~r/\A([01][0-9]|2[0-3]):[0-5][0-9]\z/

  defp task?(part, value) when part in ~w(ac dc), do: value in [0, 1]
  defp task?("charge", value), do: value in 0..100//10
  defp task?(_part, _value), do: false

  @doc "The states of the rules of a state of a hub, by id."
  def read_states(states) when is_list(states) do
    for %{"id" => id} = state <- Enum.take(states, @max_rules), id?(id), into: %{} do
      {id,
       %{
         active: state["active"] == true,
         changed: is_integer(state["changed"]) and state["changed"] > 0,
         error:
           if(state["error"] in ~w(refused unchanged unknown offline busy nopart value),
             do: state["error"]
           )
       }}
    end
  end

  def read_states(_states), do: %{}

  @doc """
  The view of the rules of a station: the list (each rule with its words
  and its state), the rule that the person edits (`draft`), the form that
  adds a condition or a task (`adding`), the help, and the state of the
  last list of rules that went to the hub.
  """
  def view(%{hub: hub} = link, device) do
    rules = (hub && hub.rules) || []
    states = (hub && hub.rule_states) || %{}

    list =
      for {rule, n} <- Enum.with_index(Enum.filter(rules, &(&1.key == device)), 1) do
        state = states[rule.id] || %{active: false, changed: false, error: nil}

        Map.merge(rule, %{
          n: n,
          if_text: Enum.map_join(rule.conditions, " AND ", &condition_text/1),
          then_text: Enum.map_join(rule.tasks, " AND ", &task_text/1),
          state_text: state_text(rule, state)
        })
      end

    draft = if link.rule_draft && link.rule_draft.key == device, do: link.rule_draft

    %{
      device: device,
      list: list,
      on: Enum.count(list, & &1.on),
      known: hub != nil,
      full: length(list) >= @per_station or length(rules) >= @max_rules,
      busy:
        link.state != "connected" or hub == nil or (link.rules_sent and MakerLink.waiting?(link)),
      draft: draft && draft_view(draft),
      adding: draft && link.rule_adding,
      help: link.rule_help,
      status: status(link),
      error: link.rule_error
    }
  end

  defp draft_view(draft) do
    Map.merge(draft, %{
      if_cards: Enum.map(draft.conditions, &condition_text/1),
      then_cards: Enum.map(draft.tasks, &task_text/1),
      parts_full: length(draft.conditions) >= @max_parts,
      # One task for each part: the AC, the DC and the AC charging speed.
      tasks_full: length(draft.tasks) >= 3,
      ready: draft.conditions != [] and draft.tasks != []
    })
  end

  defp status(%{rules_sent: true} = link) do
    cond do
      MakerLink.waiting?(link) ->
        MakerLink.command_text(link.command)

      match?(%{setup: %{cmd: "rules"}}, link.hub) and link.hub.setup.id == link.command_id ->
        MakerLink.setup_text(link.hub.setup)

      true ->
        nil
    end
  end

  defp status(_link), do: nil

  @doc "A condition in words, as a card of the screen."
  def condition_text(%{number: "time", at: at, days: days}) do
    days =
      if days in [[], Enum.to_list(0..6)],
        do: "every day",
        else: Enum.map_join(Enum.sort(days), " ", &Enum.at(@days, &1))

    "#{at} #{days}"
  end

  def condition_text(%{number: number, min: min, max: max}) do
    {_when, name, unit} = List.keyfind(@numbers, number, 0)
    value = fn v -> if unit == "%", do: "#{Format.int(v)}%", else: "#{Format.int(v)} W" end

    case {min, max} do
      {nil, max} -> "#{name} < #{value.(max)}"
      {min, nil} -> "#{name} ≥ #{value.(min)}"
      {min, max} -> "#{name} #{value.(min)} to #{value.(max)}"
    end
  end

  @doc "A task in words, as a card of the screen."
  def task_text(%{part: part, value: value}) do
    {_value, text} = List.keyfind(tasks(), "#{part}:#{value}", 0)
    text
  end

  defp state_text(%{on: false}, _state), do: "Off."

  defp state_text(_rule, %{error: error}) when error != nil,
    do: "Its last change did not work: #{MakerLink.message(hub_error(error), "hub")}"

  defp state_text(_rule, %{active: true}), do: "It sets its tasks now."
  defp state_text(_rule, %{changed: true}), do: "It made a change before. It waits now."
  defp state_text(_rule, _state), do: "It waits."

  # An error of a change of the hub, as an error of the page.
  defp hub_error(error) when error in ~w(refused unchanged unknown), do: error
  defp hub_error(error) when error in ~w(offline busy), do: "station"
  defp hub_error(_error), do: "failed"

  @doc """
  The events of the screen Automation. Each changes the link to the hub
  (`DIYWeb.MakerLink`), and the last ones send the rules.
  """
  def handle_event(event, params, socket) do
    link = socket.assigns.makers["hub"]

    case event(event, params, link) do
      {:link, link} -> {:halt, put_link(socket, link)}
      {:send, rules, link} -> send_rules(socket, link, rules)
      :none -> {:halt, socket}
    end
  end

  # A new rule for a station that the hub reads, with room for it.
  defp event("hub_rule_new", %{"key" => key}, link) do
    if ready?(link) and Enum.any?(link.stations || [], &(&1["id"] == key)) and
         count(link, key) < @per_station and length(rules(link)) < @max_rules,
       do:
         {:link,
          %{
            link
            | rule_draft: %{
                id: nil,
                key: key,
                conditions: [],
                tasks: [],
                for: 0,
                tz: nil,
                on: true
              },
              rule_adding: nil,
              rule_error: nil
          }},
       else: :none
  end

  defp event("hub_rule_edit", %{"id" => id}, link) do
    case ready?(link) && Enum.find(rules(link), &(&1.id == id)) do
      %{} = rule -> {:link, %{link | rule_draft: rule, rule_adding: nil, rule_error: nil}}
      _none -> :none
    end
  end

  defp event("hub_rule_cancel", _params, link),
    do: {:link, %{link | rule_draft: nil, rule_adding: nil, rule_error: nil}}

  defp event("hub_rule_help", _params, link), do: {:link, %{link | rule_help: not link.rule_help}}

  defp event(_event, _params, %{rule_draft: nil}), do: :none

  defp event("hub_rule_reset", _params, link),
    do:
      {:link,
       %{
         link
         | rule_draft: %{link.rule_draft | conditions: [], tasks: [], for: 0},
           rule_adding: nil,
           rule_error: nil
       }}

  defp event("hub_rule_adding", %{"kind" => kind}, link) when kind in ~w(condition task),
    do: {:link, %{link | rule_adding: kind, rule_error: nil}}

  defp event("hub_rule_adding", _params, link), do: {:link, %{link | rule_adding: nil}}

  defp event("hub_rule_condition", params, %{rule_draft: draft} = link) do
    with true <-
           length(draft.conditions) < @max_parts or {:error, "A rule has at most 4 conditions."},
         {:ok, condition, wait} <- new_condition(params) do
      draft = %{draft | conditions: draft.conditions ++ [condition], for: max(draft.for, wait)}
      {:link, %{link | rule_draft: draft, rule_adding: nil, rule_error: nil}}
    else
      {:error, text} -> {:link, %{link | rule_error: text}}
    end
  end

  defp event("hub_rule_task", %{"then" => then}, %{rule_draft: draft} = link)
       when is_binary(then) do
    with [part, value] <- String.split(then, ":"),
         {value, ""} <- Integer.parse(value),
         true <- task?(part, value),
         true <-
           not Enum.any?(draft.tasks, &(&1.part == part)) or
             {:error, "The rule has a task for that part."} do
      draft = %{draft | tasks: draft.tasks ++ [%{part: part, value: value}]}
      {:link, %{link | rule_draft: draft, rule_adding: nil, rule_error: nil}}
    else
      {:error, text} -> {:link, %{link | rule_error: text}}
      _other -> {:link, %{link | rule_error: "The task is not complete."}}
    end
  end

  defp event("hub_rule_drop", %{"kind" => kind, "index" => index}, %{rule_draft: draft} = link)
       when kind in ~w(condition task) do
    key = if kind == "condition", do: :conditions, else: :tasks

    case Integer.parse(to_string(index)) do
      {n, ""} -> {:link, %{link | rule_draft: Map.update!(draft, key, &List.delete_at(&1, n))}}
      _other -> :none
    end
  end

  defp event("hub_rule_save", _params, %{rule_draft: draft} = link) do
    cond do
      draft.conditions == [] or draft.tasks == [] ->
        {:link, %{link | rule_error: "A rule needs a condition and a task."}}

      not ready?(link) ->
        :none

      true ->
        rule = %{
          draft
          | id: draft.id || "r" <> Base.encode16(:crypto.strong_rand_bytes(6), case: :lower)
        }

        rules = rules(link)

        rules =
          if Enum.any?(rules, &(&1.id == rule.id)),
            do: Enum.map(rules, &if(&1.id == rule.id, do: rule, else: &1)),
            else: rules ++ [rule]

        {:send, rules, %{link | rule_draft: nil, rule_adding: nil}}
    end
  end

  defp event("hub_rule_delete", _params, %{rule_draft: %{id: id}} = link) when is_binary(id) do
    if ready?(link),
      do:
        {:send, Enum.reject(rules(link), &(&1.id == id)),
         %{link | rule_draft: nil, rule_adding: nil}},
      else: :none
  end

  defp event(_event, _params, _link), do: :none

  # A rule goes on or off from the list.
  @doc false
  def toggle(socket, id) do
    link = socket.assigns.makers["hub"]
    rules = rules(link)

    if ready?(link) and Enum.any?(rules, &(&1.id == id)),
      do:
        send_rules(
          socket,
          link,
          Enum.map(rules, &if(&1.id == id, do: %{&1 | on: not &1.on}, else: &1))
        ),
      else: {:halt, socket}
  end

  defp rules(link), do: (link.hub && link.hub.rules) || []
  defp count(link, key), do: Enum.count(rules(link), &(&1.key == key))

  # The page can send rules: the link works, the page knows the rules of
  # the hub, and no list of rules waits.
  defp ready?(link),
    do:
      link.state == "connected" and link.hub != nil and
        not (link.rules_sent and MakerLink.waiting?(link))

  defp new_condition(%{"when" => "time"} = params) do
    days =
      for d <- List.wrap(params["days"]),
          {n, ""} <- [Integer.parse(to_string(d))],
          n in 0..6,
          uniq: true,
          do: n

    if time?(params["at"]),
      do: {:ok, %{number: "time", at: params["at"], days: Enum.sort(days)}, 0},
      else: {:error, "Give the time of the day, as 21:00."}
  end

  defp new_condition(%{"when" => number} = params) when number in @whens do
    with {:ok, min} <- optional_number(params["min"]),
         {:ok, max} <- optional_number(params["max"]),
         true <-
           min != nil or max != nil or
             {:error, "Give a lowest number, a highest number, or both."},
         true <-
           min == nil or max == nil or min < max or
             {:error, "The lowest number must be less than the highest."},
         {:ok, wait} <- seconds(params["for"]) do
      {:ok, %{number: number, min: min, max: max}, wait}
    end
  end

  defp new_condition(_params), do: {:error, "The condition is not complete."}

  defp optional_number(value) when value in [nil, ""], do: {:ok, nil}

  defp optional_number(value) when is_binary(value) do
    case Float.parse(String.trim(value)) do
      {number, ""} when number >= 0 and number <= 1_000_000 -> {:ok, number}
      _other -> {:error, "A number of the condition is not a number from 0 to 1,000,000."}
    end
  end

  defp optional_number(_value), do: {:error, "The condition is not complete."}

  defp seconds(value) when value in [nil, ""], do: {:ok, 0}

  defp seconds(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {n, ""} when n >= 0 and n <= @max_for -> {:ok, n}
      _other -> {:error, "The wait is a whole number of seconds from 0 to 3,600."}
    end
  end

  defp seconds(_value), do: {:error, "The condition is not complete."}

  defp send_rules(socket, link, rules) do
    link = %{link | command: "pending", command_id: nil, rules_sent: true, rule_error: nil}

    {:halt,
     socket
     |> put_link(link)
     |> LiveView.push_event("maker:hub_rules", %{rules: Enum.map(rules, &json/1)})}
  end

  defp put_link(socket, link),
    do: assign(socket, makers: Map.put(socket.assigns.makers, "hub", link))

  # A rule as the hub takes it (tools/diy-hub/rules.go).
  defp json(rule) do
    %{
      id: rule.id,
      key: rule.key,
      on: rule.on,
      if: Enum.map(rule.conditions, &condition_json/1),
      then: Enum.map(rule.tasks, &Map.take(&1, [:part, :value])),
      for: rule.for,
      tz: rule.tz
    }
  end

  defp condition_json(%{number: "time"} = c), do: %{when: "time", at: c.at, days: c.days}
  defp condition_json(c), do: %{when: c.number, min: c.min, max: c.max}
end
