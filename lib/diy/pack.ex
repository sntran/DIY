defmodule DIY.Pack do
  @moduledoc """
  The `DATA` of a link (`DIY.Share` and `DIY.PlanLink`): a JSON text,
  compressed with raw DEFLATE, in base64url with no padding. The streams
  are the streams of the Compression Standard, of the library Web.
  """

  use Web, only: [CompressionStream, DecompressionStream, ReadableStream, TypeError, Uint8Array]

  # The best compression. The account of a person finds a house again by
  # its `DATA` (`DIY.Accounts`): a different level gives a different text.
  @level 9

  @doc "The `DATA` of a JSON text."
  @spec encode(String.t()) :: String.t()
  def encode(json) do
    json
    |> pipe(CompressionStream.new("deflate-raw", level: @level))
    |> Enum.map_join(&to_string/1)
    |> Base.url_encode64(padding: false)
  end

  @doc """
  The JSON text of a `DATA`. The read of the stream stops after `max`
  bytes: a small link cannot become a large text. It gives
  `{:error, :base64}`, `{:error, :inflate}` or `{:error, :too_large}` for
  a `DATA` that is not a link.
  """
  @spec decode(String.t(), pos_integer()) ::
          {:ok, String.t()} | {:error, :base64 | :inflate | :too_large}
  def decode(data, max) do
    case Base.url_decode64(data, padding: false) do
      {:ok, bytes} -> bytes |> pipe(DecompressionStream.new("deflate-raw")) |> read(max)
      :error -> {:error, :base64}
    end
  end

  # A stream with an error raises: bytes that are not DEFLATE, or that end
  # too early.
  defp read(stream, max) do
    Enum.reduce_while(stream, {:ok, ""}, fn chunk, {:ok, text} ->
      if byte_size(text) + Uint8Array.byte_length(chunk) > max,
        do: {:halt, {:error, :too_large}},
        else: {:cont, {:ok, text <> to_string(chunk)}}
    end)
  rescue
    TypeError -> {:error, :inflate}
  end

  defp pipe(bytes, transform),
    do: [bytes] |> ReadableStream.from() |> ReadableStream.pipe_through(transform)
end
