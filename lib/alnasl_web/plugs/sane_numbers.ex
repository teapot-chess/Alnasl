defmodule AlnaslWeb.Plugs.SaneNumbers do
  @moduledoc """
  A number too big for anything Alnasl counts is an address nobody has: it
  is answered as the 404 an unrouted address gets, before a page tries to
  look it up. Without this, `/round/99999999999999999999` reached the
  database, which refuses an integer past 64 bits by raising, and a mistyped
  or crawled address came back as a server error (found by walking the
  router with junk values, `AlnaslWeb.JunkParamsTest`).

  Nineteen digits or more, as a path segment or as the whole value of a
  query parameter, counts as too big. Every id, round, board, ply and time
  in a URL has fewer.
  """

  @behaviour Plug

  @digits 19

  @impl true
  def init(options), do: options

  @impl true
  def call(conn, _options) do
    if Enum.any?(conn.path_info, &huge?/1) or query_huge?(conn.query_string),
      do: raise(AlnaslWeb.NotFound),
      else: conn
  end

  defp huge?(segment), do: byte_size(segment) >= @digits and segment =~ ~r/\A-?\d+\z/

  defp query_huge?(""), do: false

  defp query_huge?(query) when is_binary(query) do
    byte_size(query) >= @digits and
      Regex.match?(~r/(?:\A|[=&,])-?\d{#{@digits},}(?:\z|[&,])/, query)
  end
end
