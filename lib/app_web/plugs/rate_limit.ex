defmodule AppWeb.Plugs.RateLimit do
  @moduledoc """
  Limita requisições por minuto. `by: :ip` vale antes da autenticação (barra enxurrada de tokens falsos);
  `by: :token` vale depois, por token (Authorization). Os limites vêm de `config :app, :rate_limits`.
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

  # Atrás de um proxy reverso, o IP real vem em x-forwarded-for. O proxy ACRESCENTA o IP de quem conectou no fim da
  # lista; o começo pode ser forjado pelo cliente, então vale o último valor.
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
