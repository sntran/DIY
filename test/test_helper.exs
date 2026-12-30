# The browser test needs a server and a browser: mix test --only browser.
DIY.Network.start()

# The longest wait for a message or for a task of a page. The default of 100
# ms is too short on a computer with much work. A wait ends with its message.
ExUnit.start(exclude: [:browser], assert_receive_timeout: 2000)
Ecto.Adapters.SQL.Sandbox.mode(DIY.Repo, :manual)
