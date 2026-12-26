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

  test "sends nothing with no URL or no token" do
    assert Mailer.deliver(@email, []) == {:error, :not_configured}

    assert Mailer.deliver(@email, url: "https://api.cloudflare.com/x", token: "") ==
             {:error, :not_configured}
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
            {{:port, {:error, :bad}}, ":port"},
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

  describe "the port" do
    @describetag :tmp_dir

    # A port program: it reads the JSON of the email (its length is the
    # argument), and then runs BODY.
    defp port(dir, body) do
      path = Path.join(dir, "sendmail")

      File.write!(
        path,
        "#!/bin/sh\nhead -c \"$1\" > #{dir}/input\necho \"$#\" > #{dir}/argc\n" <> body
      )

      File.chmod!(path, 0o755)
      path
    end

    test "sends the email to the port, with no URL and no token", %{tmp_dir: dir} do
      path =
        port(dir, """
        printf '{"success":true,"errors":[],"messages":[],"result":{"delivered":["me@example.com"]},"status":200}'
        """)

      assert Mailer.deliver(@email, port: path) ==
               {:ok, %{"delivered" => ["me@example.com"]}}

      assert File.read!(Path.join(dir, "argc")) == "1\n"

      assert JSON.decode!(File.read!(Path.join(dir, "input"))) == %{
               "from" => %{"address" => "noreply@mkfifo.com", "name" => "mkfifo.com"},
               "to" => ["me@example.com"],
               "subject" => "Hello",
               "text" => "Text"
             }
    end

    test "gives the errors of the port, with the status of the API", %{tmp_dir: dir} do
      path =
        port(dir, """
        printf '{"success":false,"errors":[{"code":"E_RATE_LIMIT_EXCEEDED","message":"Too many."}],"messages":[],"result":null,"status":429}'
        """)

      assert {:error, {429, %{"errors" => [%{"message" => "Too many."}]}}} =
               Mailer.deliver(@email, port: path)
    end

    test "gives an error for an exit status, a bad result, and a port that does not end",
         %{tmp_dir: dir} do
      assert Mailer.deliver(@email, port: port(dir, "exit 3\n")) == {:error, {:port, 3}}

      assert {:error, {:port, {:error, _reason}}} =
               Mailer.deliver(@email, port: port(dir, "printf 'not JSON'\n"))

      assert Mailer.deliver(@email, port: port(dir, "printf '{\"success\":false}'\n")) ==
               {:error, {:port, {:ok, %{"success" => false}}}}

      assert Mailer.deliver(@email,
               port: port(dir, "exec cat > /dev/null\n"),
               port_timeout: 50
             ) ==
               {:error, {:port, :timeout}}
    end

    test "gives an error for a program that ends before it reads the email" do
      path = System.find_executable("true")

      for _try <- 1..20 do
        assert {:error, {:port, {:error, _reason}}} = Mailer.deliver(@email, port: path)
      end
    end

    test "uses the URL where the port does not exist", %{tmp_dir: dir} do
      Network.stub(
        @host,
        Network.json(%{"success" => true, "result" => %{"delivered" => ["me@example.com"]}})
      )

      for path <- [Path.join(dir, "none"), ""] do
        assert Mailer.deliver(@email, [port: path] ++ @config) ==
                 {:ok, %{"delivered" => ["me@example.com"]}}
      end

      assert Mailer.deliver(@email, port: Path.join(dir, "none")) ==
               {:error, :not_configured}
    end
  end
end
