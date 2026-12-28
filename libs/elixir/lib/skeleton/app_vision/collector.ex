defmodule Skeleton.AppVision.Collector do
  @moduledoc """
  Monta o inventário a partir do que está carregado na VM: dependências Hex (com o caminho que
  trouxe cada transitiva), runtime, sistema operacional e a versão do OpenSSL.

  Só nomes e versões. Nunca lê código, configuração nem variáveis de ambiente.
  """

  # Apps que vêm com o Erlang/OTP e com o Elixir não são dependências Hex.
  # A lista é fixada na compilação (mesmo OTP do runtime, pois é a mesma imagem).
  @otp_apps (case File.ls(Path.join(to_string(:code.root_dir()), "lib")) do
               {:ok, entries} ->
                 entries |> Enum.map(&(&1 |> String.split("-") |> hd() |> String.to_atom()))

               _ ->
                 []
             end)
  @elixir_apps [:elixir, :logger, :eex, :mix, :iex, :ex_unit]
  @self :skeleton_app_vision

  @doc "Inventário completo (mapa com chaves string, pronto para JSON)."
  def collect(otp_app, environment \\ nil) when is_atom(otp_app) do
    base = %{
      "started_at" => DateTime.to_iso8601(started_at()),
      "lib" => %{"name" => "skeleton_app_vision", "version" => lib_version()},
      "os" => os(),
      "runtime" => runtime(),
      "components" => components(otp_app) ++ system_components() ++ os_packages()
    }

    base = if environment, do: Map.put(base, "environment", environment), else: base
    if sha = git_sha(), do: Map.put(base, "git_sha", sha), else: base
  end

  # Commit em execução. A lib não roda `git` (num release não há repositório): lê a configuração ou
  # a variável que o build da imagem já costuma deixar (`ARG GIT_SHA` + `ENV GIT_SHA=$GIT_SHA`).
  @sha_vars ~w(SKELETON_APP_VISION_GIT_SHA GIT_SHA SOURCE_COMMIT GITHUB_SHA COMMIT_SHA)

  @doc false
  def git_sha do
    [Application.get_env(:skeleton_app_vision, :git_sha) | Enum.map(@sha_vars, &System.get_env/1)]
    |> Enum.find_value(fn
      value when is_binary(value) -> if String.trim(value) != "", do: String.trim(value)
      _ -> nil
    end)
  end

  # ── dependências ────────────────────────────────────────────────────────

  @doc false
  def components(otp_app) do
    started = Application.started_applications() |> MapSet.new(&elem(&1, 0))

    # A própria lib fica NO grafo (é dependência do app e traz req, finch...), mas não na lista de saída.
    hex =
      Application.loaded_applications()
      |> Enum.map(&elem(&1, 0))
      |> Enum.reject(&(&1 in @otp_apps or &1 in @elixir_apps or &1 == otp_app))

    paths = dependency_paths(otp_app, hex, &deps_of/1)

    hex
    |> Enum.reject(&(&1 == @self))
    |> Enum.map(fn app ->
      # Fora do grafo (carregada, mas ninguém depende dela): nunca "direta".
      {direct, path} =
        case Map.fetch(paths, app) do
          {:ok, path} -> {path == [], path}
          :error -> {false, []}
        end

      %{
        "ecosystem" => "hex",
        "name" => Atom.to_string(app),
        "version" => version(app),
        "direct" => direct,
        "via" => Enum.map(path, &Atom.to_string/1),
        "loaded" => MapSet.member?(started, app)
      }
    end)
    |> Enum.sort_by(& &1["name"])
  end

  @doc """
  Para cada dependência Hex, o caminho (dependências que a trouxeram) a partir das diretas.
  Direta → `[]`. `deps_fun` devolve as aplicações de que um app depende (injetável para teste).
  """
  def dependency_paths(otp_app, hex_apps, deps_fun) do
    hex = MapSet.new(hex_apps)
    direct = otp_app |> deps_fun.() |> Enum.filter(&MapSet.member?(hex, &1))

    walk(Map.new(direct, &{&1, []}), direct, hex, deps_fun)
  end

  defp walk(paths, [], _hex, _deps_fun), do: paths

  defp walk(paths, frontier, hex, deps_fun) do
    {paths, next} =
      Enum.reduce(frontier, {paths, []}, fn parent, {acc, next} ->
        parent
        |> deps_fun.()
        |> Enum.filter(&(MapSet.member?(hex, &1) and not Map.has_key?(acc, &1)))
        |> Enum.reduce({acc, next}, fn child, {a, n} ->
          {Map.put(a, child, Map.fetch!(a, parent) ++ [parent]), [child | n]}
        end)
      end)

    walk(paths, Enum.reverse(next), hex, deps_fun)
  end

  defp deps_of(app), do: Application.spec(app, :applications) || []

  defp version(app) do
    case Application.spec(app, :vsn) do
      nil -> "unknown"
      vsn -> to_string(vsn)
    end
  end

  defp lib_version, do: version(@self)

  # ── runtime e SO ────────────────────────────────────────────────────────

  defp runtime do
    [
      %{"name" => "Elixir", "version" => System.version()},
      %{"name" => "Erlang/OTP", "version" => otp_version()}
    ]
  end

  # A release does not ship the OTP_VERSION file, so the full version is read while compiling,
  # on the same OTP that the release copies.
  @otp_version_file Path.join([
                      to_string(:code.root_dir()),
                      "releases",
                      to_string(:erlang.system_info(:otp_release)),
                      "OTP_VERSION"
                    ])
  @external_resource @otp_version_file
  @otp_version (case File.read(@otp_version_file) do
                  {:ok, version} -> String.trim(version)
                  _ -> nil
                end)

  defp otp_version do
    major = to_string(:erlang.system_info(:otp_release))

    # A stale build from another major must not be reported.
    if @otp_version && hd(String.split(@otp_version, ".")) == major,
      do: @otp_version,
      else: major
  end

  defp os do
    info = os_release()

    %{
      "name" => info["PRETTY_NAME"] || fallback_os_name(),
      "release" => info["VERSION_CODENAME"] || info["VERSION_ID"],
      "kernel" => kernel(),
      "id" => info["ID"],
      "version_id" => info["VERSION_ID"]
    }
  end

  defp os_release do
    with {:ok, content} <- File.read("/etc/os-release") do
      content
      |> String.split("\n", trim: true)
      |> Enum.flat_map(fn line ->
        case String.split(line, "=", parts: 2) do
          [key, value] -> [{key, String.trim(value, "\"")}]
          _ -> []
        end
      end)
      |> Map.new()
    else
      _ -> %{}
    end
  end

  defp fallback_os_name do
    case :os.type() do
      {:unix, :darwin} -> "macOS"
      {:unix, name} -> to_string(name)
      {:win32, _} -> "Windows"
    end
  end

  defp kernel do
    case System.cmd("uname", ["-r"], stderr_to_stdout: true) do
      {out, 0} -> String.trim(out)
      _ -> nil
    end
  rescue
    _ -> nil
  end

  # ── pacotes do SO ───────────────────────────────────────────────────────

  # Lê o banco do gerenciador de pacotes (não executa nada). Os avisos de Debian, Ubuntu e Alpine são
  # por pacote-fonte, então é esse nome (e a versão dele) que vai. Fora do Linux, lista vazia.
  @doc false
  def os_packages(dpkg \\ "/var/lib/dpkg/status", apk \\ "/lib/apk/db/installed") do
    cond do
      File.exists?(dpkg) -> read_packages(dpkg, "deb", &dpkg_package/1)
      File.exists?(apk) -> read_packages(apk, "apk", &apk_package/1)
      true -> []
    end
  end

  defp read_packages(path, ecosystem, parse) do
    case File.read(path) do
      {:ok, content} ->
        content
        |> String.split("\n\n", trim: true)
        |> Enum.flat_map(fn block ->
          case parse.(fields(block)) do
            {name, version} -> [package(ecosystem, name, version)]
            nil -> []
          end
        end)
        |> Enum.uniq()
        |> Enum.sort_by(&{&1["name"], &1["version"]})

      _ ->
        []
    end
  end

  # "Chave: valor" (dpkg) e "K:valor" (apk).
  defp fields(block) do
    for line <- String.split(block, "\n"),
        [key, value] <- [String.split(line, ":", parts: 2)],
        into: %{},
        do: {key, String.trim(value)}
  end

  defp dpkg_package(%{"Package" => name, "Version" => version, "Status" => status} = fields) do
    if String.ends_with?(status, " installed") do
      # "Source: openssl (3.0.11-1)": nome e, quando difere, versão do pacote-fonte.
      case Regex.run(~r/^(\S+)(?:\s+\((.+)\))?$/, fields["Source"] || name) do
        [_, source] -> {source, version}
        [_, source, source_version] -> {source, source_version}
        _ -> {name, version}
      end
    end
  end

  defp dpkg_package(_), do: nil

  defp apk_package(%{"P" => name, "V" => version} = fields), do: {fields["o"] || name, version}
  defp apk_package(_), do: nil

  defp package(ecosystem, name, version) do
    %{
      "ecosystem" => ecosystem,
      "name" => name,
      "version" => version,
      "direct" => false,
      "via" => [],
      "loaded" => nil
    }
  end

  # OpenSSL embutido na VM (alvo comum de CVEs de SO, ver `:crypto.info_lib/0`).
  defp system_components do
    with [{_name, _num, text} | _] <- safe_info_lib(),
         [_, version] <- Regex.run(~r/(\d+\.\d+\.\d+)/, to_string(text)) do
      [
        %{
          "ecosystem" => "system",
          "name" => "openssl",
          "version" => version,
          "direct" => false,
          "via" => [],
          "loaded" => true
        }
      ]
    else
      _ -> []
    end
  end

  defp safe_info_lib do
    :crypto.info_lib()
  rescue
    _ -> []
  end

  defp started_at do
    {uptime_ms, _} = :erlang.statistics(:wall_clock)
    DateTime.utc_now() |> DateTime.add(-uptime_ms, :millisecond) |> DateTime.truncate(:second)
  end
end
