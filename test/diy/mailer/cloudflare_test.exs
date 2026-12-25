defmodule DIY.Mailer.CloudflareTest do
  use ExUnit.Case, async: true

  use Web, only: [Request, Response, TypeError, await: 1]

  alias DIY.Mailer.Cloudflare
  alias DIY.Network

  @host "api.cloudflare.com"

  @config [
    url: "https://api.cloudflare.com/client/v4/accounts/acc/email/sending/send",
    token: "tok"
  ]

  defp email do
    Swoosh.Email.new(
      to: "me@example.com",
      from: {"mkfifo.com", "noreply@mkfifo.com"},
      subject: "Hello",
      text_body: "Text"
    )
  end

  test "posts the email to the URL, with the token" do
    test = self()

    Network.stub(@host, fn request ->
      send(test, {:request, request, await(Request.json(request))})
      Response.json(%{"success" => true, "result" => %{"delivered" => ["me@example.com"]}})
    end)

    assert Cloudflare.deliver(email(), @config) == {:ok, %{"delivered" => ["me@example.com"]}}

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
    Network.stub(@host, fn _request ->
      errors = [%{"code" => 10_001, "message" => "bad"}]
      Response.json(%{"success" => false, "errors" => errors}, status: 400)
    end)

    assert Cloudflare.deliver(email(), @config) == {:error, {400, ["bad"]}}

    Network.stub(@host, Network.status(502, "down"))
    assert Cloudflare.deliver(email(), @config) == {:error, {502, "down"}}

    Network.stub(@host, Network.down())
    assert {:error, %TypeError{}} = Cloudflare.deliver(email(), @config)
  end

  test "sends nothing with no URL or no token" do
    assert Cloudflare.deliver(email(), []) == {:error, :not_configured}

    assert Cloudflare.deliver(email(), url: "https://api.cloudflare.com/x", token: "") ==
             {:error, :not_configured}
  end

  test "sends the HTML body, the reply address, and only the header fields that Cloudflare accepts" do
    email =
      Swoosh.Email.new(
        to: [{"Me", "me@example.com"}, "you@example.com"],
        from: "movies@mkfifo.com",
        subject: "Hello",
        html_body: "<p>Hi</p>",
        reply_to: "theater@example.com"
      )
      |> Swoosh.Email.header("Date", "Sat, 4 Oct 2026 10:00:00 +0000")
      |> Swoosh.Email.header("X-Order", "42")
      |> Swoosh.Email.header("List-Id", "tickets")
      |> Swoosh.Email.header("X-Empty", "")
      |> Swoosh.Email.header("Received", "x")

    assert Cloudflare.body(email) == %{
             from: "movies@mkfifo.com",
             to: [%{address: "me@example.com", name: "Me"}, "you@example.com"],
             subject: "Hello",
             html: "<p>Hi</p>",
             reply_to: "theater@example.com",
             headers: %{"X-Order" => "42", "List-Id" => "tickets"}
           }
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

      assert Cloudflare.deliver(email(), port: path) ==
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

      assert Cloudflare.deliver(email(), port: path) == {:error, {429, ["Too many."]}}
    end

    test "gives an error for an exit status, a bad result, and a port that does not end",
         %{tmp_dir: dir} do
      assert Cloudflare.deliver(email(), port: port(dir, "exit 3\n")) == {:error, {:port, 3}}

      assert {:error, {:port, {:error, _reason}}} =
               Cloudflare.deliver(email(), port: port(dir, "printf 'not JSON'\n"))

      assert Cloudflare.deliver(email(), port: port(dir, "printf '{\"success\":false}'\n")) ==
               {:error, {:port, {:ok, %{"success" => false}}}}

      assert Cloudflare.deliver(email(),
               port: port(dir, "exec cat > /dev/null\n"),
               port_timeout: 50
             ) ==
               {:error, {:port, :timeout}}
    end

    test "uses the URL where the port does not exist", %{tmp_dir: dir} do
      Network.stub(
        @host,
        Network.json(%{"success" => true, "result" => %{"delivered" => ["me@example.com"]}})
      )

      for path <- [Path.join(dir, "none"), ""] do
        assert Cloudflare.deliver(email(), [port: path] ++ @config) ==
                 {:ok, %{"delivered" => ["me@example.com"]}}
      end

      assert Cloudflare.deliver(email(), port: Path.join(dir, "none")) ==
               {:error, :not_configured}
    end
  end
end
