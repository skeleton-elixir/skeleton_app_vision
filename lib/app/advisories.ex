defmodule App.Advisories do
  @moduledoc """
  Cruza o inventário de cada aplicação com os avisos de segurança publicados no OSV.dev, sem IA.

  | Inventário | Consulta no OSV |
  |---|---|
  | dependência `hex` | ecossistema `Hex` |
  | dependência `npm` | ecossistema `npm` |
  | pacote `deb` / `apk` | `Debian:N`, `Ubuntu:N.N[:LTS]` ou `Alpine:vN.N`, conforme o SO reportado |
  | runtime Erlang/OTP | repositório `github.com/erlang/otp`, pela tag `OTP-x.y` |

  Nos pacotes do SO só viram achado os avisos **com correção publicada** (dá para agir: atualizar a imagem).
  Os sem correção são contados em `unfixed`. `config :app, :advisories, include_unfixed: true` grava todos,
  e `ignore: ["nome"]` deixa de enviar pacotes privados ao OSV.
  """
  require Logger

  alias App.Advisories.{CVSS, OSV}
  alias App.Findings
  alias App.Inventory.{Component, Project}
  alias App.Repo

  import Ecto.Query

  @languages %{"hex" => "Hex", "npm" => "npm"}
  @system ~w(deb apk)

  def enabled?, do: config(:enabled, true)

  defp config(key, default),
    do: Keyword.get(Application.get_env(:app, :advisories, []), key, default)

  @doc "Cruza em segundo plano (quando um inventário novo chega)."
  def check_later(%Project{} = project) do
    if enabled?() do
      Task.Supervisor.start_child(App.TaskSupervisor, fn -> check(project) end)
    end

    :ok
  end

  @doc "Cruza todas as aplicações: um pacote pode ganhar um aviso sem que nada mude nelas."
  def check_all do
    Project
    |> where([p], not is_nil(p.current_snapshot_id))
    |> Repo.all()
    |> Enum.map(&check/1)
  end

  @doc """
  Cruza o inventário atual de uma aplicação. Devolve `{:ok, %{checked:, found:, unfixed:}}`.
  Se o OSV falhar, devolve `{:error, motivo}` e não mexe em nenhum achado.
  """
  def check(%Project{} = project) do
    project = Repo.get!(Project, project.id) |> Repo.preload(:current_snapshot)

    case project.current_snapshot do
      nil -> {:ok, %{checked: 0, found: 0, unfixed: 0}}
      snapshot -> check_snapshot(project, snapshot)
    end
  end

  defp check_snapshot(project, snapshot) do
    components = Component |> where(snapshot_id: ^snapshot.id) |> Repo.all()
    targets = targets(components, snapshot)
    queries = Enum.map(targets, & &1.query)

    with {:ok, flags} <- OSV.vulnerable(queries),
         hits = for({target, true} <- Enum.zip(targets, flags), do: target),
         {:ok, results} <- fetch(hits) do
      {items, unfixed} =
        Enum.reduce(results, {[], 0}, fn {target, vulns}, {items, unfixed} ->
          {new, skipped} = items(target, vulns)
          {items ++ new, unfixed + skipped}
        end)

      Findings.record_advisories(project, items)
      {:ok, %{checked: length(targets), found: length(items), unfixed: unfixed}}
    else
      {:error, reason} = error ->
        Logger.warning("[advisories] OSV falhou: #{inspect(reason)}")
        error
    end
  end

  defp fetch(targets) do
    targets
    |> Task.async_stream(&{&1, OSV.query(&1.query)}, max_concurrency: 6, timeout: 120_000)
    |> Enum.reduce_while({:ok, []}, fn
      {:ok, {target, {:ok, vulns}}}, {:ok, acc} -> {:cont, {:ok, [{target, vulns} | acc]}}
      {:ok, {_, error}}, _ -> {:halt, error}
    end)
  end

  @doc false
  def targets(components, snapshot) do
    distro = distro(snapshot.os)
    ignore = config(:ignore, [])

    packages =
      Enum.flat_map(components, fn c ->
        ecosystem = @languages[c.ecosystem] || (c.ecosystem in @system && distro)

        if ecosystem && c.name not in ignore && c.version != "unknown" do
          [target(c.ecosystem, c.name, c.version, ecosystem, c.name, c.version)]
        else
          []
        end
      end)

    otp =
      for %{"name" => "Erlang/OTP", "version" => version} <- snapshot.runtime do
        target(
          "runtime",
          "Erlang/OTP",
          version,
          "GIT",
          "github.com/erlang/otp",
          "OTP-" <> version
        )
      end

    Enum.uniq(packages ++ otp)
  end

  defp target(ecosystem, package, version, osv_ecosystem, osv_name, osv_version) do
    %{
      ecosystem: ecosystem,
      package: package,
      version: version,
      osv_ecosystem: osv_ecosystem,
      query: %{package: %{ecosystem: osv_ecosystem, name: osv_name}, version: osv_version}
    }
  end

  # Ecossistema do OSV para os pacotes do SO, a partir do /etc/os-release reportado.
  @doc false
  def distro(%{"id" => "debian", "version_id" => v}) when is_binary(v), do: "Debian:#{major(v)}"

  def distro(%{"id" => "ubuntu", "version_id" => v}) when is_binary(v) do
    lts = if Regex.match?(~r/^\d*[02468]\.04$/, v), do: ":LTS", else: ""
    "Ubuntu:#{v}#{lts}"
  end

  def distro(%{"id" => "alpine", "version_id" => v}) when is_binary(v),
    do: "Alpine:v" <> (v |> String.split(".") |> Enum.take(2) |> Enum.join("."))

  def distro(_), do: nil

  defp major(version), do: version |> String.split(".") |> hd()

  # Um achado por vulnerabilidade: a mesma falha costuma vir duplicada (EEF + GHSA).
  defp items(target, vulns) do
    system? = target.ecosystem in @system

    vulns
    |> Enum.reject(& &1["withdrawn"])
    |> group_by_alias()
    |> Enum.reduce({[], 0}, fn group, {items, skipped} ->
      fixed = Enum.find_value(group, &fixed_in(&1, target))

      if system? and is_nil(fixed) and not config(:include_unfixed, false) do
        {items, skipped + 1}
      else
        {[item(target, group, fixed) | items], skipped}
      end
    end)
  end

  defp ids(vuln), do: [vuln["id"] | (vuln["aliases"] || []) ++ (vuln["upstream"] || [])]

  defp group_by_alias(vulns) do
    Enum.reduce(vulns, [], fn vuln, groups ->
      mine = MapSet.new(ids(vuln))

      {same, other} =
        Enum.split_with(groups, fn group ->
          Enum.any?(group, &(not MapSet.disjoint?(mine, MapSet.new(ids(&1)))))
        end)

      [[vuln | Enum.concat(same)] | other]
    end)
  end

  defp item(target, group, fixed) do
    ids = group |> Enum.flat_map(&ids/1) |> Enum.map(&distro_id/1) |> Enum.uniq()
    cve = Enum.find(ids, &String.starts_with?(&1, "CVE-"))
    # O registro com classificação própria (GHSA, Ubuntu) decide a severidade.
    rated = Enum.find(group, hd(group), &get_in(&1, ["database_specific", "severity"]))
    title = Enum.find_value(group, & &1["summary"]) || "#{cve || hd(ids)} em #{target.package}"

    %{
      advisory_id: cve || hd(ids),
      aliases: ids,
      package: target.package,
      ecosystem: target.ecosystem,
      installed_version: target.version,
      fixed_in: fixed,
      severity: CVSS.severity(rated),
      title: String.slice(title, 0, 250),
      detail: Enum.find_value(group, & &1["details"]) |> clip(),
      recommendation:
        if(fixed,
          do: "Atualizar #{target.package} para #{fixed} ou superior.",
          else: "Ainda não há versão corrigida publicada."
        ) <> " https://osv.dev/vulnerability/#{hd(group)["id"]}"
    }
  end

  # "DEBIAN-CVE-2024-1" e "UBUNTU-CVE-2024-1" são o CVE-2024-1.
  defp distro_id(id), do: String.replace(id, ~r/^(DEBIAN|UBUNTU|ALPINE)-/, "")

  defp clip(nil), do: nil
  defp clip(text), do: String.slice(text, 0, 4000)

  # Primeira correção do ramo em que a versão instalada está.
  defp fixed_in(vuln, %{osv_ecosystem: "GIT"} = target) do
    # Nos registros de repositório os eventos são commits; as versões ficam em `extracted_events`.
    fixes =
      for affected <- vuln["affected"] || [],
          range <- affected["ranges"] || [],
          entry <- get_in(range, ["database_specific", "extracted_events"]) || [],
          %{"fixed" => fixed} <- entry["range"] || [entry],
          version = String.replace_prefix(fixed, "OTP-", ""),
          # Some entries only name the commit, and a fix for another release series does not help.
          Regex.match?(~r/^\d+(\.\d+)*$/, version),
          major(version) == major(target.version),
          do: version

    List.first(fixes)
  end

  defp fixed_in(vuln, target) do
    fixes =
      for affected <- vuln["affected"] || [],
          same_package?(affected, target),
          range <- affected["ranges"] || [],
          range["type"] != "GIT",
          %{"fixed" => fixed} <- range["events"] || [],
          do: fixed

    nearest_fix(fixes, target.version)
  end

  defp same_package?(affected, target) do
    get_in(affected, ["package", "name"]) == target.query.package.name and
      get_in(affected, ["package", "ecosystem"]) == target.osv_ecosystem
  end

  # Com várias correções (uma por ramo), a do mesmo número principal; senão, a primeira.
  defp nearest_fix([], _version), do: nil

  defp nearest_fix(fixes, version) do
    major = major(version)
    Enum.find(fixes, hd(fixes), &(major(&1) == major))
  end
end
