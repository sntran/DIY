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

  - `:url`: the URL that gets each email, with `Web.fetch/2` (`DIY.Fetch`).
    On Cloudflare, `worker.js` maps this URL to the binding `EMAIL`
    (`sendmail.js`). So the email does not go to the network, and it needs
    no token. On a different host, the URL is the REST API:
    `https://api.cloudflare.com/client/v4/accounts/ACCOUNT/email/sending/send`.
  - `:token`: an API token that can send emails, for the REST API.
  - `:log`: `true` in development. The log shows the email, and the app
    does not send it.

  With no URL, the app does not send the email: the result is
  `{:error, :not_configured}`.
  """
  use Web, only: [AbortSignal]

  require Logger

  @type email :: %{
          from: %{address: String.t(), name: String.t()},
          to: [String.t()],
          subject: String.t(),
          text: String.t()
        }

  # The time limit of a request, in milliseconds.
  @timeout 15_000

  @doc """
  Sends one email. The result has the answer of the service: for an error,
  its status and its body.
  """
  @spec deliver(email(), keyword()) :: {:ok, term()} | {:error, term()}
  def deliver(email, config \\ Application.get_env(:diy, __MODULE__, [])) do
    cond do
      config[:log] ->
        Logger.info(
          "The email to #{Enum.join(email.to, ", ")}: #{email.subject}\n\n#{email.text}"
        )

        {:ok, nil}

      config[:url] in [nil, ""] ->
        {:error, :not_configured}

      true ->
        email |> JSON.encode!() |> post(config[:url], config[:token])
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

  defp post(json, url, token) do
    url
    |> DIY.Fetch.json(
      method: "POST",
      headers: headers(token),
      body: json,
      signal: AbortSignal.timeout(@timeout)
    )
    |> result()
  end

  defp headers(token) when is_binary(token) and token != "",
    do: Map.put(headers(nil), "authorization", "Bearer " <> token)

  defp headers(_none), do: %{"content-type" => "application/json"}

  defp result({:ok, 200, %{"success" => true} = body}), do: {:ok, body["result"]}
  defp result({:ok, status, body}), do: {:error, {status, body}}
  defp result({:error, exception}), do: {:error, exception}
end
