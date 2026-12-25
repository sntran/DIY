defmodule DIY.Mailer.Cloudflare do
  @moduledoc """
  The Swoosh adapter for an HTTP API with the JSON of the REST API of
  Cloudflare Email Service. It sends one email with `POST URL`, and the
  token in `Authorization: Bearer TOKEN`, as for each email API. The URL
  is the REST API of Cloudflare:
  `https://api.cloudflare.com/client/v4/accounts/ACCOUNT/email/sending/send`,
  with an API token that can send emails. In the Worker, the email goes to
  the port of the VM first, with no URL and no token.

  The configuration (`config/runtime.exs`):

  - `:port`: the path of a port of the VM that sends the email, first:
    `/env/SENDMAIL`. In the Worker, the object `Beam` of `worker.js` puts
    `SENDMAIL` in the env of the VM, and `port/3` of `sendmail.js` sends
    the email with the binding `EMAIL`. The port gets the JSON of the
    email, with its length as the argument, and gives the JSON of the REST
    API. It needs no URL and no token. Where the port does not exist
    (natively, and with a runtime of BEAM.com before ports),
    `Port.open/2` raises, and the adapter uses the URL.
  - `:port_timeout`: the time limit of the port in milliseconds, 15000
    by default. The API has the same time limit.
  - `:url`: the URL of the API.
  - `:token`: the token of the API.

  With no port, and no URL or no token, the email is not sent: the result
  is `{:error, :not_configured}`.

  Cloudflare sets `Date`, `Message-ID` and the fields of MIME. It accepts
  only a list of other header fields, and the fields `X-...`. The adapter
  sends only these fields, and ignores the others.
  """

  use Swoosh.Adapter
  use Web, only: [AbortSignal]

  # The time limit of the port and of the API, in milliseconds.
  @timeout 15_000

  # The header fields that Cloudflare accepts, other than X-...
  @allowed ~w(in-reply-to references thread-index thread-topic list-unsubscribe
              list-unsubscribe-post list-id list-archive list-help list-owner list-post
              list-subscribe precedence content-language keywords comments importance
              priority sensitivity organization require-recipient-valid-since expires
              reply-by archived-at)
  @x ~r/\AX-[A-Za-z0-9_-]{1,98}\z/

  @impl true
  def deliver(%Swoosh.Email{} = email, config) do
    case port(config[:port], email, Keyword.get(config, :port_timeout, @timeout)) do
      :no_port -> http(email, config)
      result -> result
    end
  end

  # The email goes to the port: its JSON, with the length as the argument.
  # The port reads that number of bytes (the VM cannot end the input of a
  # port and still read its output), gives the JSON of the result, and
  # ends.
  defp port(path, email, timeout) when is_binary(path) and path != "" do
    json = email |> body() |> JSON.encode!()

    case open(path, [Integer.to_string(byte_size(json))]) do
      {:ok, port} ->
        Port.command(port, json)
        collect(port, [], timeout)

      :no_port ->
        :no_port
    end
  end

  defp port(_none, _email, _timeout), do: :no_port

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
    do: {:error, {status, errors(body)}}

  defp port_result(other), do: {:error, {:port, other}}

  defp http(email, config) do
    with url when is_binary(url) and url != "" <- config[:url],
         token when is_binary(token) and token != "" <- config[:token] do
      headers = %{"authorization" => "Bearer " <> token, "content-type" => "application/json"}
      init = [method: "POST", headers: headers, body: JSON.encode!(body(email))]

      url
      |> DIY.Fetch.json([signal: AbortSignal.timeout(@timeout)] ++ init)
      |> result()
    else
      _missing -> {:error, :not_configured}
    end
  end

  defp result({:ok, 200, %{"success" => true} = body}), do: {:ok, body["result"]}
  defp result({:ok, status, body}), do: {:error, {status, errors(body)}}
  defp result({:error, exception}), do: {:error, exception}

  defp errors(%{"errors" => errors}) when is_list(errors),
    do: Enum.map(errors, &Map.get(&1, "message"))

  defp errors(body), do: body

  @doc false
  @spec body(Swoosh.Email.t()) :: map()
  def body(%Swoosh.Email{} = email) do
    %{
      from: address(email.from),
      to: Enum.map(email.to, &address/1),
      subject: email.subject
    }
    |> put(:text, email.text_body)
    |> put(:html, email.html_body)
    |> put(:reply_to, email.reply_to && address(email.reply_to))
    |> put(:headers, headers(email.headers))
  end

  defp address({"", address}), do: address
  defp address({name, address}), do: %{address: address, name: name}

  defp headers(headers) do
    headers =
      for {name, value} <- headers,
          String.downcase(name) in @allowed or name =~ @x,
          value != "",
          into: %{},
          do: {name, value}

    if headers == %{}, do: nil, else: headers
  end

  defp put(body, _key, nil), do: body
  defp put(body, key, value), do: Map.put(body, key, value)
end
