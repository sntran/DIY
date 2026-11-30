defmodule DIYWeb.AccountComponents do
  @moduledoc """
  The parts of the pages of the accounts (`DIYWeb.UserLive`): a field of a
  form with its errors, in the language of the page.
  """
  use DIYWeb, :html

  @doc """
  A field of a form: a label, an input, and the errors of the field after
  a change or a send.
  """
  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :type, :string, default: "text"
  attr :rest, :global, include: ~w(autocomplete required readonly minlength maxlength)

  def field(assigns) do
    errors = if Phoenix.Component.used_input?(assigns.field), do: assigns.field.errors, else: []
    assigns = assign(assigns, :errors, Enum.map(errors, &error/1))

    ~H"""
    <label class="block space-y-1">
      <span class="text-sm">{@label}</span>
      <input
        type={@type}
        id={@field.id}
        name={@field.name}
        value={if @type != "password", do: @field.value}
        spellcheck="false"
        aria-invalid={@errors != [] && "true"}
        aria-describedby={@errors != [] && "#{@field.id}-error"}
        class={["input input-sm w-full", @errors != [] && "input-error"]}
        {@rest}
      />
      <span
        :if={@errors != []}
        id={"#{@field.id}-error"}
        role="alert"
        class="block text-sm text-error"
      >
        {Enum.join(@errors, " ")}
      </span>
    </label>
    """
  end

  @doc """
  The text of an error of a changeset, in the language of the page. The
  messages are keys of the domain `errors` (`DIY.Accounts.User`).
  """
  def error({message, opts}), do: Gettext.dgettext(DIY.Gettext, "errors", message, Map.new(opts))
end
