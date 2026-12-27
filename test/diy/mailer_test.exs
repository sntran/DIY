defmodule DIY.MailerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import ExUnit.CaptureLog

  use Web, only: [Request, Response, TypeError, await: 1]

  alias DIY.{Mailer, Network}

  @host "api.cloudflare.com"

  @config [
    url: "https://api.cloudflare.com/client/v4/accounts/acc/email/sending/send",
    token: "tok"
  ]

  @email %{
    from: %{address: "noreply@mkfifo.com", name: "mkfifo.com"},
    to: ["me@example.com"],
    subject: "Hello",
    text: "Text"
  }

  test "posts the email to the URL, with the token" do
    test = self()

    Network.stub(@host, fn request ->
      send(test, {:request, request, await(Request.json(request))})
      Response.json(%{"success" => true, "result" => %{"delivered" => ["me@example.com"]}})
    end)

    assert Mailer.deliver(@email, @config) == {:ok, %{"delivered" => ["me@example.com"]}}

    assert_received {:request, %{method: "POST"} = request, body}
    assert Request.url(request) == @config[:url]
    assert Network.header(request, "authorization") == "Bearer tok"
    assert Network.header(request, "content-type") == "application/json"

    assert body == %{
             "from" => %{"address" => "noreply@mkfifo.com", "name" => "mkfifo.com"},
             "to" => ["me@example.com"],
             "subject" => "Hello",
             "text" => "Text"
           }
  end

  test "gives the errors of Cloudflare" do
    body = %{"success" => false, "errors" => [%{"code" => 10_001, "message" => "bad"}]}
    Network.stub(@host, fn _request -> Response.json(body, status: 400) end)
    assert Mailer.deliver(@email, @config) == {:error, {400, body}}

    Network.stub(@host, Network.status(502, "down"))
    assert Mailer.deliver(@email, @config) == {:error, {502, "down"}}

    Network.stub(@host, Network.down())
    assert {:error, %TypeError{}} = Mailer.deliver(@email, @config)
  end

  test "sends the email with no token to a URL that needs none" do
    test = self()

    Network.stub("mail.internal", fn request ->
      send(test, {:request, request})
      Response.json(%{"success" => true, "result" => %{"messageId" => "<1@mkfifo.com>"}})
    end)

    for token <- [nil, ""] do
      assert Mailer.deliver(@email, url: "http://mail.internal/send", token: token) ==
               {:ok, %{"messageId" => "<1@mkfifo.com>"}}

      assert_received {:request, request}
      assert Request.url(request) == "http://mail.internal/send"
      assert Network.header(request, "authorization") == nil
      assert Network.header(request, "content-type") == "application/json"
    end
  end

  test "sends nothing with no URL" do
    for config <- [[], [url: nil, token: "tok"], [url: "", token: "tok"]] do
      assert Mailer.deliver(@email, config) == {:error, :not_configured}
    end
  end

  test "the log shows the email in development, and the app sends nothing" do
    Logger.put_module_level(Mailer, :info)
    on_exit(fn -> Logger.delete_module_level(Mailer) end)

    log =
      capture_log(fn -> assert Mailer.deliver(@email, [log: true] ++ @config) == {:ok, nil} end)

    assert log =~ "The email to me@example.com: Hello"
    assert log =~ "Text"
  end

  describe "error_kind/1" do
    test "gives the kind of each error" do
      for {error, kind} <- [
            {{502, "body"}, "502"},
            {{:down, {:error, :bad}}, ":down"},
            {:not_configured, ":not_configured"},
            {%TypeError{message: "me@example.com"}, "Web.TypeError"},
            {{{%RuntimeError{message: "me@example.com"}, []}, {GenServer, :call, []}},
             "RuntimeError"},
            {"me@example.com", "other"},
            {{}, "other"}
          ] do
        assert Mailer.error_kind(error) == kind
      end
    end

    property "has no text of the error" do
      text = constant("me@example.com")
      leaf = one_of([text, map(text, &%RuntimeError{message: &1}), integer(), constant(:error)])

      error =
        tree(leaf, fn part ->
          one_of([
            list_of(part, max_length: 3),
            map(list_of(part, max_length: 3), &List.to_tuple/1),
            map(part, &%{to: &1})
          ])
        end)

      check all(error <- error) do
        refute Mailer.error_kind(error) =~ "me@example.com"
      end
    end
  end
end
