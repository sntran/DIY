defmodule DIYWeb do
  @moduledoc """
  The parts of the web interface: `use DIYWeb, :router`, `:live_view`,
  `:html` and `:verified_routes`. Each one gives the imports and the
  aliases of that kind of module.
  """

  def static_paths, do: ~w(assets fonts images van-planner favicon.ico robots.txt)

  def router do
    quote do
      use Phoenix.Router, helpers: false

      # Import common connection and controller functions to use in pipelines
      import Plug.Conn
      import Phoenix.Controller
      import Phoenix.LiveView.Router
    end
  end

  def live_view do
    quote do
      use Phoenix.LiveView

      unquote(html_helpers())
    end
  end

  def html do
    quote do
      use Phoenix.Component

      # Import convenience functions from controllers
      import Phoenix.Controller,
        only: [get_csrf_token: 0, view_module: 1, view_template: 1]

      # Include general helpers for rendering HTML
      unquote(html_helpers())
    end
  end

  defp html_helpers do
    quote do
      # HTML escaping functionality
      import Phoenix.HTML
      # Core UI components
      import DIYWeb.CoreComponents
      # The texts in the language of the page
      use Gettext, backend: DIY.Gettext

      # Common modules used in templates
      alias Phoenix.LiveView.JS
      alias DIYWeb.Layouts

      # Routes generation with the ~p sigil
      unquote(verified_routes())
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: DIYWeb.Endpoint,
        router: DIYWeb.Router,
        statics: DIYWeb.static_paths()
    end
  end

  @doc """
  When used, dispatch to the appropriate controller/live_view/etc.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
