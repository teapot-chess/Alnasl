defmodule AlnaslWeb.JunkParamsTest do
  @moduledoc """
  Every GET page, asked for with the path segment a bookmark, a crawler or a
  broken link produces: zero, negative, huge, non-numeric, encoded, very
  long; and with junk in the query. A page, a redirect or a 404 is fine; a
  5xx is not. The router is walked, so a page added later is checked too.
  """
  use AlnaslWeb.SiteCase, async: false

  @moduletag :capture_log
  @moduletag :simple_mode

  @junk [
    "0",
    "-1",
    "1",
    "99999999999999999999999999",
    "abc",
    "1.5",
    "%00",
    "%FF",
    "..%2f..%2fetc%2fpasswd",
    "a b",
    "é",
    String.duplicate("x", 3000)
  ]

  @query_keys ~w(round board page q sort tab view id n no ply fen lang theme to from
                 game hall tournament filter cat limit offset since after code token)

  defp routes do
    AlnaslWeb.Router.__routes__()
    |> Enum.filter(&(&1.verb == :get))
    |> Enum.reject(&String.starts_with?(&1.path, "/dev"))
    |> Enum.reject(&String.contains?(&1.path, "*"))
  end

  defp status(conn, path) do
    conn |> get(path) |> Map.get(:status)
  rescue
    e -> if Plug.Exception.status(e) < 500, do: 400, else: {:raised, e.__struct__}
  catch
    kind, reason -> {kind, reason |> inspect() |> String.slice(0, 80)}
  end

  defp bad?(status), do: status == nil or is_tuple(status) or status >= 500

  for mode <- ["simple", "full"] do
    test "no GET page answers a junk path segment with a 5xx (#{mode})", %{conn: conn} do
      Alnasl.Settings.put("ui_mode", unquote(mode))

      bad =
        for route <- Enum.filter(routes(), &String.contains?(&1.path, ":")),
            junk <- @junk,
            path = fill(route.path, junk),
            status = status(conn, path),
            bad?(status),
            do: {String.slice(path, 0, 90), status}

      assert bad == [], "5xx or crash: #{inspect(Enum.take(bad, 25))}"
    end

    test "no GET page answers junk query parameters with a 5xx (#{mode})", %{conn: conn} do
      Alnasl.Settings.put("ui_mode", unquote(mode))

      bad =
        for route <- routes(),
            junk <- ["0", "-1", "99999999999999999999999999", "abc", "%FF", "a,b,,", "1-"],
            path = fill(route.path, "1") <> "?" <> query(junk),
            status = status(conn, path),
            bad?(status),
            do: {String.slice(path, 0, 110), status}

      assert bad == [], "5xx or crash: #{inspect(Enum.take(bad, 25))}"
    end
  end

  test "a number too big to be anything is a plain 404", %{conn: conn} do
    assert_error_sent(404, fn -> get(conn, "/round/99999999999999999999") end)
    assert_error_sent(404, fn -> get(conn, "/t/1/round/1/board/99999999999999999999") end)
    assert_error_sent(404, fn -> get(conn, "/?round=99999999999999999999") end)
    # An ordinary address, a timestamp in milliseconds and a long word are not touched.
    assert conn |> get("/?since=1700000000000") |> Map.get(:status) < 500
    assert conn |> get("/?q=" <> String.duplicate("x", 40)) |> Map.get(:status) < 500
  end

  defp query(junk), do: Enum.map_join(@query_keys, "&", &"#{&1}=#{junk}")

  defp fill(path, junk) do
    path
    |> String.split("/")
    |> Enum.map(fn
      ":" <> _name -> junk
      segment -> segment
    end)
    |> Enum.join("/")
  end
end
