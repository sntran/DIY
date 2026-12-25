defmodule DIY.SecretTest do
  @moduledoc """
  The crypto of the app (`DIY.Secret`), against `:crypto` of Erlang. The
  tables keep hashes and boxes that the app made with `:crypto`: the two
  must agree.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias DIY.Secret

  test "random bytes" do
    assert byte_size(Secret.random(32)) == 32
    assert Secret.random(32) != Secret.random(32)
  end

  test "a name for a text" do
    name = Secret.name("192.0.2.1", "one")
    assert name =~ ~r/\A[A-Za-z0-9_-]{22}\z/
    assert Secret.name("192.0.2.1", "one") == name
    assert Secret.name("192.0.2.1", "two") != name
    assert Secret.name("192.0.2.2", "one") != name

    secret = Application.fetch_env!(:diy, DIYWeb.Endpoint)[:secret_key_base]
    key = :crypto.mac(:hmac, :sha256, secret, "one")
    <<start::binary-16, _rest::binary>> = :crypto.mac(:hmac, :sha256, key, "192.0.2.1")
    assert Base.url_decode64!(name, padding: false) == start
  end

  property "a hash and an HMAC" do
    check all(key <- binary(min_length: 1), text <- binary()) do
      assert Secret.hash(text) == :crypto.hash(:sha256, text)
      assert Secret.hmac(key, text) == :crypto.mac(:hmac, :sha256, key, text)
    end
  end

  property "a box opens only with its key and its purpose, and with no change" do
    check all(
            key <- binary(length: 32),
            other <- binary(length: 32),
            text <- binary(),
            {at, by} <- {integer(0..10_000), integer(1..255)}
          ) do
      box = Secret.seal(key, text, "links")
      assert Secret.open(key, box, "links") == {:ok, text}
      assert Secret.open(key, box, "other") == :error
      if other != key, do: assert(Secret.open(other, box, "links") == :error)

      at = rem(at, byte_size(box))
      <<head::binary-size(^at), byte, rest::binary>> = box

      assert Secret.open(key, <<head::binary, Bitwise.bxor(byte, by), rest::binary>>, "links") ==
               :error
    end
  end

  property "the boxes of :crypto open, and :crypto opens the boxes" do
    check all(key <- binary(length: 32), iv <- binary(length: 12), text <- binary()) do
      {box, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, text, "links", true)
      assert Secret.open(key, iv <> tag <> box, "links") == {:ok, text}

      <<iv::binary-12, tag::binary-16, box::binary>> = Secret.seal(key, text, "links")
      cipher = :aes_256_gcm
      assert :crypto.crypto_one_time_aead(cipher, key, iv, box, "links", tag, false) == text
    end
  end

  test "a box that is too short" do
    assert Secret.open(<<0::256>>, "short", "links") == :error
  end
end
