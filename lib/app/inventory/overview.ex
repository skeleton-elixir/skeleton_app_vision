defmodule App.Inventory.Overview do
  @moduledoc """
  The real data behind the home panel: one line per application and environment that has reported,
  with system, runtime, dependencies and the open findings (from agents or propagated).

  Everything comes from the database. The map shows only a sample of the dependencies (those with a finding
  and the direct ones); the full inventory stays available to agents over MCP.
  """
  use Gettext, backend: AppWeb.Gettext
  import Ecto.Query

  alias App.Findings.Finding
  alias App.Inventory.{Component, Project}
  alias App.Repo

  @os_ecosystems ~w(debian ubuntu alpine system apk deb rpm)
  @map_deps 8
  @list_deps 40
  @severities ~w(critical high medium low info)

  @doc "Applications (per environment) with an inventory, in map order: highest risk first."
  def apps do
    projects =
      Project
      |> where([p], not is_nil(p.current_snapshot_id))
      |> preload([:current_snapshot, :source])
      |> Repo.all()

    snapshot_ids = Enum.map(projects, & &1.current_snapshot_id)
    project_ids = Enum.map(projects, & &1.id)

    components =
      Component
      |> where([c], c.snapshot_id in ^snapshot_ids)
      |> Repo.all()
      |> Enum.group_by(& &1.snapshot_id)

    findings =
      Finding
      |> where([f], f.project_id in ^project_ids and f.status == "open")
      |> Repo.all()
      |> Enum.group_by(& &1.project_id)

    per_source = Enum.frequencies_by(projects, & &1.source_id)
    popularity = popularity(components)

    projects
    |> Enum.map(fn p ->
      build(
        p,
        Map.get(components, p.current_snapshot_id, []),
        Map.get(findings, p.id, []),
        per_source,
        popularity
      )
    end)
    |> Enum.sort_by(&{-risk(&1), &1.name})
    |> Enum.with_index()
    |> Enum.map(fn {app, i} -> %{app | color: i} end)
  end

  @doc "Registered AI agents (Tokens → AI access), with last use."
  def agents do
    App.Agents.list_tokens()
    |> Enum.reject(& &1.revoked_at)
    |> Enum.map(fn t ->
      %{
        id: t.id,
        name: t.name,
        last: last_used(t.last_used_at),
        state: if(recent?(t.last_used_at), do: :active, else: :idle)
      }
    end)
  end

  def mcp_endpoint, do: AppWeb.Endpoint.url() <> "/mcp"
  def mcp_version, do: "2.0"

  # ── assembly ─────────────────────────────────────────────────────────────

  defp build(project, components, findings, per_source, popularity) do
    snapshot = project.current_snapshot

    {os_components, lib_components} =
      Enum.split_with(components, &(&1.ecosystem in @os_ecosystems))

    cves = findings |> Enum.map(&cve/1) |> Enum.sort_by(&{-rank(&1.severity), &1.package})
    by_package = Enum.group_by(cves, & &1.package)

    deps = deps(lib_components, by_package)

    os_names = MapSet.new(os_components, & &1.name)
    os_hit? = Enum.any?(cves, &(&1.package in os_names or &1.ecosystem in @os_ecosystems))

    %{
      id: project.id,
      name: label(project, per_source),
      stack: stack(project.stack),
      env: project.environment,
      reported_min: minutes_since(project.last_seen_at),
      git_sha: snapshot.git_sha,
      commit_href: commit_href(project.source, snapshot.git_sha),
      runtime: Enum.map(snapshot.runtime || [], &{&1["name"], &1["version"]}),
      os: %{
        name: get_in(snapshot.os, ["name"]) || gettext("Unknown system"),
        release: get_in(snapshot.os, ["release"]) || "—",
        kernel: get_in(snapshot.os, ["kernel"]) || "—",
        status: if(os_hit?, do: :vulnerable, else: :ok)
      },
      deps: deps.listed,
      deps_total: length(lib_components),
      lines: lines(stack(project.stack), lib_components, deps.all, cves, popularity),
      cves: cves,
      findings: reports(cves),
      color: 0
    }
  end

  # One map line per ecosystem of the application (Elixir packages, npm packages...). The first one is
  # the application's own stack: it carries the system, the runtime and whatever fits no other line.
  defp lines(stack, components, deps, cves, popularity) do
    own = Map.get(%{elixir: "hex", python: "pypi", ruby: "rubygems"}, stack, "npm")

    [main | others] =
      case components |> Enum.map(& &1.ecosystem) |> Enum.uniq() do
        [] -> [own]
        list -> Enum.sort_by(list, &{&1 != own, &1})
      end

    for ecosystem <- [main | others] do
      main? = ecosystem == main

      %{
        ecosystem: ecosystem,
        main?: main?,
        mono: mono(ecosystem, stack),
        label: language(ecosystem, stack),
        stations: deps |> Enum.filter(&(&1.ecosystem == ecosystem)) |> stations(popularity),
        cves:
          Enum.filter(cves, fn cve ->
            cve.ecosystem == ecosystem or (main? and cve.ecosystem not in others)
          end)
      }
    end
  end

  defp mono("hex", _), do: "Ex"
  defp mono("npm", :react), do: "Re"
  defp mono("npm", :react_native), do: "RN"
  defp mono("npm", _), do: "JS"
  defp mono("pypi", _), do: "Py"
  defp mono("rubygems", _), do: "Rb"
  defp mono(other, _), do: other |> String.slice(0, 2) |> String.capitalize()

  defp language("hex", _), do: "Elixir"
  defp language("npm", :react), do: "React"
  defp language("npm", :react_native), do: "React Native"
  defp language("npm", _), do: "JavaScript"
  defp language("pypi", _), do: "Python"
  defp language("rubygems", _), do: "Ruby"
  defp language(other, _), do: other

  # With more than one environment of the same application, the name carries the environment.
  defp label(project, per_source) do
    if Map.get(per_source, project.source_id, 1) > 1,
      do: "#{project.name} · #{project.environment}",
      else: project.name
  end

  # Commit link only when the repository is known and has the GitHub/GitLab shape (/commit/<sha>).
  defp commit_href(%{repository_url: url}, sha) when is_binary(url) and is_binary(sha) do
    case App.Inventory.Source.repository_href(url) do
      nil -> nil
      href -> href |> String.replace_suffix(".git", "") |> Kernel.<>("/commit/" <> sha)
    end
  end

  defp commit_href(_source, _sha), do: nil

  defp stack("elixir"), do: :elixir
  defp stack("react_native"), do: :react_native
  defp stack("python"), do: :python
  defp stack("ruby"), do: :ruby
  defp stack("python"), do: :python
  defp stack("ruby"), do: :ruby
  defp stack(_), do: :react

  defp deps(components, by_package) do
    all =
      components
      |> Enum.map(fn c ->
        # The same name may exist in two ecosystems (`decimal` on Hex and on npm).
        hits =
          by_package
          |> Map.get(c.name, [])
          |> Enum.filter(&(is_nil(&1.ecosystem) or String.downcase(&1.ecosystem) == c.ecosystem))

        worst = hits |> Enum.map(& &1.severity) |> Enum.sort_by(&(-rank(&1))) |> List.first()

        %{
          name: c.name,
          ecosystem: c.ecosystem,
          installed: c.version,
          latest: hits |> Enum.map(& &1.fixed_in) |> Enum.find(& &1) || c.version,
          severity: worst,
          status: if(worst, do: :vulnerable, else: :ok),
          via: c.via || [],
          direct: c.direct,
          reach: reach_of(hits)
        }
      end)
      |> Enum.sort_by(&{-rank(&1.severity), not (&1.direct == true), &1.name})

    %{all: all, listed: Enum.take(all, @list_deps)}
  end

  # The map stations: what has a finding first, then the direct dependencies. Within a line, in global
  # order (most used first) so the same package lands in the same column on neighbouring lines.
  defp stations(all, popularity) do
    all
    |> Enum.filter(&(&1.status == :vulnerable or &1.direct == true))
    |> Enum.take(@map_deps)
    |> Enum.sort_by(&{-Map.get(popularity, &1.name, 0), &1.name})
  end

  defp popularity(components_by_snapshot) do
    components_by_snapshot
    |> Map.values()
    |> Enum.flat_map(fn list -> list |> Enum.map(& &1.name) |> Enum.uniq() end)
    |> Enum.frequencies()
  end

  defp cve(f) do
    severity = if f.severity in @severities, do: String.to_existing_atom(f.severity), else: :info

    %{
      id: f.id,
      advisory: f.advisory_id || gettext("no identifier"),
      severity: severity,
      package: f.package,
      ecosystem: f.ecosystem,
      installed: f.current_version || f.installed_version,
      fixed_in: f.fixed_in,
      summary: f.title,
      reach: reach_atom(f.reachability),
      evidence: f.evidence || gettext("Analysis not run yet"),
      origin: f.origin,
      confidence: f.confidence,
      propagated_from: f.propagated_from,
      reported_by: f.reported_by,
      detail: f.detail,
      recommendation: f.recommendation,
      evidence_text: f.evidence,
      solution: f.solution,
      solution_by: f.solution_by
    }
  end

  defp reach_atom("reachable"), do: :reachable
  defp reach_atom("unreachable"), do: :unreachable
  defp reach_atom(_), do: :unknown

  # Reachable wins; it is only "no call path" when every finding of the package is.
  defp reach_of([]), do: nil

  defp reach_of(hits) do
    states = Enum.map(hits, & &1.reach)

    cond do
      :reachable in states -> :reachable
      Enum.all?(states, &(&1 == :unreachable)) -> :unreachable
      true -> :unknown
    end
  end

  # What the agents said (recommendation), most severe first, only from whoever analyzed.
  # Findings the server writes by itself. Anything else was touched by an agent.
  @automatic ["osv.dev", "skeleton-app-vision"]

  # What agents wrote, on their own findings or on the official (OSV) ones.
  defp reports(cves) do
    cves
    |> Enum.filter(&(&1.solution || &1.reported_by not in @automatic))
    |> Enum.take(3)
    |> Enum.map(
      &%{
        agent: &1.solution_by || &1.reported_by,
        title: "#{&1.advisory} · #{&1.summary}",
        detail: &1.solution || first_present([&1.evidence_text, &1.detail]),
        command: &1.reported_by not in @automatic && &1.recommendation
      }
    )
  end

  defp first_present(texts), do: Enum.find(texts, "", &(&1 not in [nil, ""]))

  defp rank(nil), do: 0
  defp rank(:critical), do: 5
  defp rank(:high), do: 4
  defp rank(:medium), do: 3
  defp rank(:low), do: 2
  defp rank(_), do: 1

  defp risk(app), do: app.cves |> Enum.map(&rank(&1.severity)) |> Enum.sum()

  defp minutes_since(nil), do: 0
  defp minutes_since(at), do: max(div(DateTime.diff(DateTime.utc_now(), at, :second), 60), 0)

  defp recent?(nil), do: false
  defp recent?(at), do: DateTime.diff(DateTime.utc_now(), at, :second) < 3600

  defp last_used(nil), do: gettext("never used")

  defp last_used(at) do
    min = minutes_since(at)

    cond do
      min < 1 -> gettext("now")
      min < 60 -> gettext("%{count} min ago", count: min)
      min < 1440 -> gettext("%{count} h ago", count: div(min, 60))
      true -> ngettext("%{count} day ago", "%{count} days ago", div(min, 1440))
    end
  end
end
