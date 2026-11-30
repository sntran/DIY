defmodule DIY.Mailer.CloudflareTest do
  use ExUnit.Case, async: true

  alias DIY.Mailer.Cloudflare

  @config [
    url: "https://api.cloudflare.com/client/v4/accounts/acc/email/sending/send",
    token: "tok",
    req_options: [plug: {Req.Test, __MODULE__}, retry: false]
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

    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:request, conn.method, conn.request_path, conn.req_headers, JSON.decode!(body)})
      Req.Test.json(conn, %{"success" => true, "result" => %{"delivered" => ["me@example.com"]}})
    end)

    assert Cloudflare.deliver(email(), @config) == {:ok, %{"delivered" => ["me@example.com"]}}

    assert_received {:request, "POST", "/client/v4/accounts/acc/email/sending/send", headers,
                     body}

    assert {"authorization", "Bearer tok"} in headers

    assert body == %{
             "from" => %{"address" => "noreply@mkfifo.com", "name" => "mkfifo.com"},
             "to" => ["me@example.com"],
             "subject" => "Hello",
             "text" => "Text"
           }
  end

  test "gives the errors of Cloudflare" do
    Req.Test.stub(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_status(400)
      |> Req.Test.json(%{
        "success" => false,
        "errors" => [%{"code" => 10_001, "message" => "bad"}]
      })
    end)

    assert Cloudflare.deliver(email(), @config) == {:error, {400, ["bad"]}}

    Req.Test.stub(__MODULE__, &Plug.Conn.send_resp(&1, 502, "down"))
    assert Cloudflare.deliver(email(), @config) == {:error, {502, "down"}}

    Req.Test.stub(__MODULE__, &Req.Test.transport_error(&1, :econnrefused))

    assert {:error, %Req.TransportError{reason: :econnrefused}} =
             Cloudflare.deliver(email(), @config)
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
      Req.Test.stub(__MODULE__, fn conn ->
        Req.Test.json(conn, %{"success" => true, "result" => %{"delivered" => ["me@example.com"]}})
      end)

      for path <- [Path.join(dir, "none"), ""] do
        assert Cloudflare.deliver(email(), [port: path] ++ @config) ==
                 {:ok, %{"delivered" => ["me@example.com"]}}
      end

      assert Cloudflare.deliver(email(), port: Path.join(dir, "none")) ==
               {:error, :not_configured}
    end
  end
end
