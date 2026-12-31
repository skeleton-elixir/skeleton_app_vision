defmodule App.Advisories do
  @moduledoc """
  Matches each application's inventory against the security advisories published on OSV.dev, with no AI.

  | Inventory | OSV query |
  |---|---|
  | `hex` dependency | `Hex` ecosystem |
  | `npm` dependency | `npm` ecosystem |
  | `pypi` dependency | `PyPI` ecosystem |
  | `rubygems` dependency | `RubyGems` ecosystem |
  | `deb` / `apk` package | `Debian:N`, `Ubuntu:N.N[:LTS]` or `Alpine:vN.N`, according to the reported OS |
  | Erlang/OTP runtime | `github.com/erlang/otp` repository, by the `OTP-x.y` tag |

  For OS packages only advisories **with a published fix** become findings (you can act: update the image).
  Those without a fix are counted in `unfixed`. `config :app, :advisories, include_unfixed: true` records all of them,
  and `ignore: ["name"]` stops private packages from being sent to OSV.
  """
  use Gettext, backend: AppWeb.Gettext
  require Logger

  alias App.Advisories.{CVSS, OSV}
  alias App.Findings
  alias App.Inventory.{Component, History, Project}
  alias App.Repo

  import Ecto.Query

  @languages %{"hex" => "Hex", "npm" => "npm", "pypi" => "PyPI", "rubygems" => "RubyGems"}
  @system ~w(deb apk)

  def enabled?, do: config(:enabled, true)

  defp config(key, default),
    do: Keyword.get(Application.get_env(:app, :advisories, []), key, default)

  @doc "Matches in the background (when a new inventory arrives)."
  def check_later(%Project{} = project) do
    if enabled?() do
      Task.Supervisor.start_child(App.TaskSupervisor, fn -> check(project) end)
    end

    :ok
  end

  @doc "Matches every application: a package may get an advisory without anything changing in them."
  def check_all do
    Project
    |> where([p], not is_nil(p.current_snapshot_id))
    |> Repo.all()
    |> Enum.map(&check/1)
  end

  @doc """
  Matches an application's current inventory. Returns `{:ok, %{checked:, found:, unfixed:}}`.
  If OSV fails, returns `{:error, reason}` and touches no finding.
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
      record_version(project, snapshot)
      {:ok, %{checked: length(targets), found: length(items), unfixed: unfixed}}
    else
      {:error, reason} = error ->
        Logger.warning("[advisories] OSV failed: #{inspect(reason)}")
        error
    end
  end

  defp record_version(project, snapshot) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    snapshot |> Ecto.Changeset.change(checked_at: now) |> Repo.update!()

    # A newer version may have arrived while OSV was answering.
    if Repo.get!(Project, project.id).current_snapshot_id == snapshot.id,
      do: History.capture(project, snapshot.id)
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

  # OSV ecosystem for the OS packages, from the reported /etc/os-release.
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

  # One finding per vulnerability: the same flaw usually comes duplicated (EEF + GHSA).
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
    # The record with its own rating (GHSA, Ubuntu) decides the severity.
    rated = Enum.find(group, hd(group), &get_in(&1, ["database_specific", "severity"]))

    title =
      Enum.find_value(group, & &1["summary"]) ||
        gettext("%{id} in %{package}", id: cve || hd(ids), package: target.package)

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
          do:
            gettext("Upgrade %{package} to %{version} or later.",
              package: target.package,
              version: fixed
            ),
          else: gettext("No fixed version has been published yet.")
        ) <> " https://osv.dev/vulnerability/#{hd(group)["id"]}"
    }
  end

  # "DEBIAN-CVE-2024-1" and "UBUNTU-CVE-2024-1" are CVE-2024-1.
  defp distro_id(id), do: String.replace(id, ~r/^(DEBIAN|UBUNTU|ALPINE)-/, "")

  defp clip(nil), do: nil
  defp clip(text), do: String.slice(text, 0, 4000)

  # First fix of the branch the installed version is on.
  defp fixed_in(vuln, %{osv_ecosystem: "GIT"} = target) do
    # In repository records the events are commits; the versions are in `extracted_events`.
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

  # With several fixes (one per branch), the one with the same major number; otherwise the first.
  defp nearest_fix([], _version), do: nil

  defp nearest_fix(fixes, version) do
    major = major(version)
    Enum.find(fixes, hd(fixes), &(major(&1) == major))
  end
end
