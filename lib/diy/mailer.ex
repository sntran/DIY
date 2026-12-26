defmodule DIY.Mailer do
  @moduledoc """
  The emails of the accounts (`DIY.Accounts.UserNotifier`): the links to
  sign in and to change the email address. Cloudflare Email Service sends
  them. An email is a map in the form of the JSON of its REST API:

      %{
        from: %{address: "noreply@mkfifo.com", name: "Small Steps Home"},
        to: ["me@example.com"],
        subject: "Sign in to Small Steps Home",
        text: "Open this link."
      }

  Cloudflare sets `Date`, `Message-ID` and the fields of MIME.

  The configuration (`config/runtime.exs`):

  - `:port`: the path of a port of the VM that sends the email, first:
    `/env/SENDMAIL`. In the Worker, the object `Beam` of `worker.js` puts
    `SENDMAIL` in the env of the VM, and `port/3` of `sendmail.js` sends
    the email with the binding `EMAIL`. The port gets the JSON of the
    email, with its length as the argument, and gives the JSON of the REST
    API. It needs no URL and no token. Where the port does not exist
    (natively), `Port.open/2` raises, and the app uses the URL.
  - `:port_timeout`: the time limit of the port in milliseconds, 15000
    by default. The API has the same time limit.
  - `:url` and `:token`: the URL of the REST API, and an API token that can
    send emails. The app sends the email with `Web.fetch/2` (`DIY.Fetch`):
    `POST https://api.cloudflare.com/client/v4/accounts/ACCOUNT/email/sending/send`.
  - `:log`: `true` in development. The log shows the email, and the app
    does not send it.

  With no port, and no URL or no token, the app does not send the email:
  the result is `{:error, :not_configured}`.
  """
  use Web, only: [AbortSignal]

  require Logger

  @type email :: %{
          from: %{address: String.t(), name: String.t()},
          to: [String.t()],
          subject: String.t(),
          text: String.t()
        }

  # The time limit of the port and of the API, in milliseconds.
  @timeout 15_000

  @doc """
  Sends one email. The result has the answer of the service: for an error,
  its status and its body.
  """
  @spec deliver(email(), keyword()) :: {:ok, term()} | {:error, term()}
  def deliver(email, config \\ Application.get_env(:diy, __MODULE__, [])) do
    if config[:log] do
      Logger.info("The email to #{Enum.join(email.to, ", ")}: #{email.subject}\n\n#{email.text}")
      {:ok, nil}
    else
      json = JSON.encode!(email)

      with :no_port <- port(config[:port], json, config[:port_timeout] || @timeout),
           do: http(json, config)
    end
  end

  @doc """
  The kind of an error, for the log. It has no other data of the error: the
  data can have the address or the text of the email.
  """
  @spec error_kind(term()) :: String.t()
  def error_kind(error) when is_tuple(error) and tuple_size(error) > 0,
    do: error |> elem(0) |> error_kind()

  def error_kind(%module{}), do: inspect(module)
  def error_kind(error) when is_atom(error) or is_integer(error), do: inspect(error)
  def error_kind(_error), do: "other"

  # The email goes to the port: its JSON, with the length as the argument.
  # The port reads that number of bytes (the VM cannot end the input of a
  # port and still read its output), gives the JSON of the result, and
  # ends.
  defp port(path, json, timeout) when is_binary(path) and path != "" do
    with {:ok, port} <- open(path, [Integer.to_string(byte_size(json))]) do
      # Port.command/2 raises when the program ended before it read the
      # email, and the error has the email in it. A message does not raise.
      send(port, {self(), {:command, json}})
      collect(port, [], timeout)
    end
  end

  defp port(_none, _json, _timeout), do: :no_port

  defp open(path, args) do
    {:ok, Port.open({:spawn_executable, path}, [:binary, :exit_status, args: args])}
  rescue
    ErlangError -> :no_port
  end

  defp collect(port, data, timeout) do
    receive do
      {^port, {:data, part}} ->
        collect(port, [data | part], timeout)

      {^port, {:exit_status, 0}} ->
        data |> IO.iodata_to_binary() |> JSON.decode() |> port_result()

      {^port, {:exit_status, status}} ->
        {:error, {:port, status}}
    after
      timeout ->
        Port.close(port)
        {:error, {:port, :timeout}}
    end
  end

  defp port_result({:ok, %{"success" => true} = body}), do: {:ok, body["result"]}

  defp port_result({:ok, %{"status" => status} = body}) when is_integer(status),
    do: {:error, {status, body}}

  defp port_result(other), do: {:error, {:port, other}}

  defp http(json, config) do
    with url when is_binary(url) and url != "" <- config[:url],
         token when is_binary(token) and token != "" <- config[:token] do
      headers = %{"authorization" => "Bearer " <> token, "content-type" => "application/json"}

      url
      |> DIY.Fetch.json(
        method: "POST",
        headers: headers,
        body: json,
        signal: AbortSignal.timeout(@timeout)
      )
      |> result()
    else
      _missing -> {:error, :not_configured}
    end
  end

  defp result({:ok, 200, %{"success" => true} = body}), do: {:ok, body["result"]}
  defp result({:ok, status, body}), do: {:error, {status, body}}
  defp result({:error, exception}), do: {:error, exception}
end
