defmodule AppWeb.Plugs.RateLimit do
  @moduledoc """
  Limits requests per minute. `by: :ip` applies before authentication (stops floods of fake tokens);
  `by: :token` applies after it, per token (Authorization). Limits come from `config :app, :rate_limits`.
  """
  import Plug.Conn

  alias App.RateLimiter

  @window 60

  def init(opts), do: opts

  def call(conn, opts) do
    scope = Keyword.fetch!(opts, :scope)
    by = Keyword.fetch!(opts, :by)

    case RateLimiter.hit({scope, by, identity(conn, by)}, limit(scope, by), @window) do
      {:ok, _left} ->
        conn

      {:error, retry_after} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(retry_after))
        |> put_resp_content_type("application/json")
        |> send_resp(429, Jason.encode!(%{error: "rate_limited", retry_after: retry_after}))
        |> halt()
    end
  end

  defp limit(scope, by) do
    :app |> Application.get_env(:rate_limits, %{}) |> Map.get({scope, by}, default(scope, by))
  end

  defp default(:ingest, :ip), do: 300
  defp default(:ingest, :token), do: 60
  defp default(:mcp, :ip), do: 600
  defp default(:mcp, :token), do: 300
  defp default(:oauth, :ip), do: 60
  defp default(:login, :ip), do: 10

  defp identity(conn, :token) do
    conn |> get_req_header("authorization") |> List.first() |> to_string() |> hash()
  end

  # Behind a reverse proxy the real IP comes in x-forwarded-for. The proxy APPENDS the IP of whoever connected to the end of
  # the list; the beginning can be forged by the client, so the last value wins.
  defp identity(conn, :ip) do
    case get_req_header(conn, "x-forwarded-for") do
      [_ | _] = values ->
        values |> Enum.join(",") |> String.split(",") |> List.last() |> String.trim()

      [] ->
        conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end

  defp hash(value),
    do: :crypto.hash(:sha256, value) |> Base.encode16(case: :lower) |> binary_part(0, 16)
end
