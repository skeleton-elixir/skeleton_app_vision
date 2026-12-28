defmodule App.Advisories.OSV do
  @moduledoc """
  Client for [OSV.dev](https://osv.dev), the public database that aggregates the official advisories of the
  Erlang Ecosystem Foundation (Hex), GitHub (npm), Debian, Ubuntu and Alpine. No key required.

  Only the ecosystem, name and version of each package leave from here: never the application name.
  """

  @url "https://api.osv.dev/v1"
  @batch 500
  @max_pages 10

  @doc "For each query (in order), says whether there is any advisory. One request for up to #{@batch} packages."
  def vulnerable(queries) do
    queries
    |> Enum.chunk_every(@batch)
    |> Enum.reduce_while({:ok, []}, fn chunk, {:ok, acc} ->
      case post("/querybatch", %{queries: chunk}) do
        {:ok, %{"results" => results}} when length(results) == length(chunk) ->
          {:cont, {:ok, acc ++ Enum.map(results, &(Map.get(&1, "vulns", []) != []))}}

        {:ok, _} ->
          {:halt, {:error, :unexpected_response}}

        error ->
          {:halt, error}
      end
    end)
  end

  @doc "Full advisories of a package at a version."
  def query(query), do: page(query, nil, [], 1)

  defp page(query, token, acc, n) do
    body = if token, do: Map.put(query, :page_token, token), else: query

    with {:ok, response} <- post("/query", body) do
      acc = acc ++ Map.get(response, "vulns", [])

      case response["next_page_token"] do
        next when is_binary(next) and n < @max_pages -> page(query, next, acc, n + 1)
        _ -> {:ok, acc}
      end
    end
  end

  defp post(path, body) do
    options =
      [url: @url <> path, json: body, receive_timeout: 30_000, retry: :transient, max_retries: 2] ++
        Application.get_env(:app, :osv_req_options, [])

    case Req.post(options) do
      {:ok, %{status: 200, body: %{} = response}} -> {:ok, response}
      {:ok, %{status: status}} -> {:error, {:http, status}}
      {:error, error} -> {:error, error}
    end
  end
end
