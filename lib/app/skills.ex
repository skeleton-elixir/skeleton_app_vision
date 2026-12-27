defmodule App.Skills do
  @moduledoc """
  Skills servidas pelo MCP (extensão `io.modelcontextprotocol/skills`).

  Cada skill é uma pasta em `priv/skills/<nome>/` com um `SKILL.md` (frontmatter YAML com `name` e
  `description`) e arquivos de apoio (`references/*.md`). O servidor as anuncia em `skills/list` e
  `skills/get`; o conteúdo de cada arquivo é lido por `resources/read` em `skill://<nome>/<arquivo>`.

  Tudo é lido do disco a cada chamada: editar um `.md` não exige recompilar.
  """
  require Logger

  @name_format ~r/^[a-z0-9]+(-[a-z0-9]+)*$/
  @segment_format ~r/^[A-Za-z0-9][A-Za-z0-9_.-]*$/
  # Limites por skill, da especificação da extensão.
  @max_resources 512
  @max_bytes 16 * 1024 * 1024
  @ttl_ms :timer.minutes(5)

  # `:skills_root` existe só para os testes apontarem para uma pasta temporária.
  def root,
    do: Application.get_env(:app, :skills_root) || Application.app_dir(:app, "priv/skills")

  @doc "Resultado de `skills/list`."
  def list_result do
    %{"resultType" => "complete", "skills" => list()}
    |> Map.merge(cache_hints())
  end

  @doc "Resultado de `skills/get` para uma entrada já resolvida."
  def get_result(entry) do
    %{"resultType" => "complete", "skill" => entry}
    |> Map.merge(cache_hints())
  end

  # Exige autenticação, então a resposta não deve ir para cache compartilhado.
  defp cache_hints, do: %{"ttlMs" => @ttl_ms, "cacheScope" => "private"}

  @doc "Todas as skills válidas, em ordem de nome."
  def list do
    case File.ls(root()) do
      {:ok, dirs} -> dirs |> Enum.sort() |> Enum.flat_map(&load/1)
      {:error, _} -> []
    end
  end

  @doc "Acha uma skill pela URI do `SKILL.md`."
  def get(uri) when is_binary(uri) do
    case Enum.find(list(), &(&1["uri"] == uri)) do
      nil -> :error
      entry -> {:ok, entry}
    end
  end

  def get(_), do: :error

  @doc """
  Lê um arquivo de uma skill. Só devolve arquivos que a própria skill lista: não há como sair da pasta
  (`..`, caminhos absolutos e nomes estranhos são recusados).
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

  # ── carga ───────────────────────────────────────────────────────────────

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
        Logger.warning("[skills] ignorando #{inspect(dir)}: #{inspect(reason)}")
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
  Lê o frontmatter YAML do `SKILL.md`. Suporta o que as skills usam: chaves simples (`chave: valor`) e
  um nível de mapa aninhado por indentação (como `metadata:`). Não é um parser YAML completo.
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
