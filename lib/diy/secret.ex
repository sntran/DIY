defmodule DIY.Secret do
  @moduledoc """
  The random bytes, the hashes and the encryption of the app, with the Web
  Cryptography API of the library Web (`Web.Crypto`, `Web.SubtleCrypto`).
  """

  use Web, only: [Crypto, Promise, SubtleCrypto, Uint8Array, await: 1]

  # AES-GCM: the bytes of the random start value, and of the tag that
  # proves the text.
  @iv 12
  @tag 16

  @doc "Random bytes."
  @spec random(pos_integer()) :: binary()
  def random(size), do: size |> Uint8Array.new() |> Crypto.get_random_values() |> to_string()

  @doc "The SHA-256 of a text."
  @spec hash(binary()) :: binary()
  def hash(text), do: "SHA-256" |> SubtleCrypto.digest(text) |> bytes()

  @doc "The HMAC (SHA-256) of a text."
  @spec hmac(binary(), binary()) :: binary()
  def hmac(key, text),
    do:
      "HMAC"
      |> SubtleCrypto.sign(key(key, %{name: "HMAC", hash: "SHA-256"}, "sign"), text)
      |> bytes()

  @doc """
  A text that stands for `text` and does not tell it: the HMAC, with a key
  for `purpose` from the secret key base. It has 128 bits, in base64url.
  """
  @spec name(String.t(), String.t()) :: String.t()
  def name(text, purpose) do
    :diy
    |> Application.fetch_env!(DIYWeb.Endpoint)
    |> Keyword.fetch!(:secret_key_base)
    |> hmac(purpose)
    |> hmac(text)
    |> binary_part(0, 16)
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Encrypts a text with AES-256-GCM: the start value, the tag, and the
  encrypted text. `purpose` is a text that `open/3` must have too.
  """
  @spec seal(binary(), String.t(), String.t()) :: binary()
  def seal(key, text, purpose) do
    iv = random(@iv)

    # The API puts the tag at the end.
    sealed =
      gcm(iv, purpose) |> SubtleCrypto.encrypt(key(key, "AES-GCM", "encrypt"), text) |> bytes()

    size = byte_size(sealed) - @tag
    <<box::binary-size(^size), tag::binary>> = sealed
    iv <> tag <> box
  end

  @doc "The text of a box of `seal/3`, or `:error` when a person changed it."
  @spec open(binary(), binary(), String.t()) :: {:ok, binary()} | :error
  def open(key, <<iv::binary-size(@iv), tag::binary-size(@tag), box::binary>>, purpose) do
    gcm(iv, purpose)
    |> SubtleCrypto.decrypt(key(key, "AES-GCM", "decrypt"), box <> tag)
    |> Promise.then(&{:ok, to_string(&1)}, fn _error -> :error end)
    |> await()
  end

  def open(_key, _box, _purpose), do: :error

  defp gcm(iv, purpose), do: %{name: "AES-GCM", iv: iv, additional_data: purpose}

  defp key(bytes, algorithm, use),
    do: await(SubtleCrypto.import_key("raw", bytes, algorithm, false, [use]))

  defp bytes(promise), do: promise |> await() |> to_string()
end
