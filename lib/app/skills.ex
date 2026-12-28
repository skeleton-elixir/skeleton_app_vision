defmodule App.Skills do
  @moduledoc """
  Skills served over MCP (`io.modelcontextprotocol/skills` extension).

  Each skill is a folder in `priv/skills/<name>/` with a `SKILL.md` (YAML frontmatter with `name` and
  `description`) and supporting files (`references/*.md`). The server announces them in `skills/list` and
  `skills/get`; each file's content is read with `resources/read` at `skill://<name>/<file>`.
  Translated copies (`*.pt-BR.md`) are documentation for people: they are neither listed nor served.

  Everything is read from disk on each call: editing a `.md` needs no recompile.
  """
  require Logger

  @name_format ~r/^[a-z0-9]+(-[a-z0-9]+)*$/
  @segment_format ~r/^[A-Za-z0-9][A-Za-z0-9_.-]*$/
  # Per-skill limits, from the extension specification.
  @max_resources 512
  @max_bytes 16 * 1024 * 1024
  @ttl_ms :timer.minutes(5)

  # `:skills_root` exists only so tests can point to a temporary folder.
  def root,
    do: Application.get_env(:app, :skills_root) || Application.app_dir(:app, "priv/skills")

  @doc "Result of `skills/list`."
  def list_result do
    %{"resultType" => "complete", "skills" => list()}
    |> Map.merge(cache_hints())
  end

  @doc "Result of `skills/get` for an already resolved entry."
  def get_result(entry) do
    %{"resultType" => "complete", "skill" => entry}
    |> Map.merge(cache_hints())
  end

  # Requires authentication, so the response must not go to a shared cache.
  defp cache_hints, do: %{"ttlMs" => @ttl_ms, "cacheScope" => "private"}

  @doc "Every valid skill, ordered by name."
  def list do
    case File.ls(root()) do
      {:ok, dirs} -> dirs |> Enum.sort() |> Enum.flat_map(&load/1)
      {:error, _} -> []
    end
  end

  @doc "Finds a skill by its `SKILL.md` URI."
  def get(uri) when is_binary(uri) do
    case Enum.find(list(), &(&1["uri"] == uri)) do
      nil -> :error
      entry -> {:ok, entry}
    end
  end

  def get(_), do: :error

  @doc """
  Reads a file of a skill. Only returns files the skill itself lists: there is no way out of the folder
  (`..`, absolute paths and odd names are refused).
  """
  def read(skill, relative_path) when is_binary(skill) and is_binary(relative_path) do
    with true <- Regex.match?(@name_format, skill),
         segments = Path.split(relative_path),
         true <- segments != [] and Enum.all?(segments, &Regex.match?(@segment_format, &1)),
         {:ok, files} <- files(skill),
         true <- Enum.join(segments, "/") in files,
         {:ok, text} <- File.read(Path.join([root(), skill | segments])) do
      {:ok, text}
    else
      _ -> :error
    end
  end

  def read(_, _), do: :error

  # ── loading ───────────────────────────────────────────────────────────────

  defp load(dir) do
    with true <- Regex.match?(@name_format, dir) and byte_size(dir) <= 64,
         {:ok, skill_md} <- File.read(Path.join([root(), dir, "SKILL.md"])),
         {:ok, frontmatter} <- parse_frontmatter(skill_md),
         :ok <- validate(frontmatter, dir),
         {:ok, files} <- files(dir),
         {:ok, resources} <- resources(dir, files) do
      [
        %{
          "uri" => "skill://#{dir}/SKILL.md",
          "frontmatter" => frontmatter,
          "resources" => resources
        }
      ]
    else
      reason ->
        Logger.warning("[skills] ignoring #{inspect(dir)}: #{inspect(reason)}")
        []
    end
  end

  defp validate(%{"name" => name, "description" => description}, dir)
       when is_binary(description) and description != "" do
    if name == dir, do: :ok, else: {:error, :name_differs_from_directory}
  end

  defp validate(_, _), do: {:error, :missing_name_or_description}

  defp files(skill) do
    base = Path.join(root(), skill)

    if File.dir?(base) do
      files =
        base
        |> Path.join("**/*")
        |> Path.wildcard()
        |> Enum.filter(&File.regular?/1)
        |> Enum.map(&Path.relative_to(&1, base))
        |> Enum.reject(&String.ends_with?(&1, ".pt-BR.md"))
        |> Enum.sort()

      {:ok, files}
    else
      {:error, :not_a_directory}
    end
  end

  defp resources(dir, files) do
    entries =
      Enum.map(files, fn rel ->
        content = File.read!(Path.join([root(), dir, rel]))

        %{
          "uri" => "skill://#{dir}/#{rel}",
          "digest" => "sha256:" <> Base.encode16(:crypto.hash(:sha256, content), case: :lower),
          "size" => byte_size(content)
        }
      end)

    cond do
      length(entries) > @max_resources -> {:error, :too_many_resources}
      Enum.sum(Enum.map(entries, & &1["size"])) > @max_bytes -> {:error, :too_large}
      true -> {:ok, entries}
    end
  end

  # ── frontmatter ─────────────────────────────────────────────────────────

  @doc """
  Reads the YAML frontmatter of `SKILL.md`. Supports what the skills use: simple keys (`key: value`) and one
  level of map nested by indentation (such as `metadata:`). It is not a full YAML parser.
  """
  def parse_frontmatter(text) do
    case Regex.run(~r/\A---\r?\n(.*?)\r?\n---\r?\n/s, text) do
      [_, block] -> {:ok, block |> String.split(~r/\r?\n/) |> parse_lines(%{}, nil)}
      _ -> {:error, :no_frontmatter}
    end
  end

  defp parse_lines([], acc, _current), do: acc

  defp parse_lines([line | rest], acc, current) do
    cond do
      String.trim(line) == "" ->
        parse_lines(rest, acc, current)

      String.starts_with?(line, " ") and current != nil ->
        case split_pair(String.trim(line)) do
          {key, value} ->
            parse_lines(rest, update_in(acc, [current], &Map.put(&1, key, value)), current)

          nil ->
            parse_lines(rest, acc, current)
        end

      true ->
        case split_pair(line) do
          {key, ""} -> parse_lines(rest, Map.put(acc, key, %{}), key)
          {key, value} -> parse_lines(rest, Map.put(acc, key, value), nil)
          nil -> parse_lines(rest, acc, nil)
        end
    end
  end

  defp split_pair(line) do
    case String.split(line, ":", parts: 2) do
      [key, value] -> {String.trim(key), unquote_value(String.trim(value))}
      _ -> nil
    end
  end

  defp unquote_value("\"" <> rest = value),
    do: if(String.ends_with?(rest, "\""), do: String.slice(rest, 0..-2//1), else: value)

  defp unquote_value("'" <> rest = value),
    do: if(String.ends_with?(rest, "'"), do: String.slice(rest, 0..-2//1), else: value)

  defp unquote_value(value), do: value
end
