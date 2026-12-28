defmodule App.Inventory.Overview do
  @moduledoc """
  Os dados reais que alimentam o painel inicial: uma linha por aplicação e ambiente que já reportou,
  com sistema, runtime, dependências e os achados abertos (de agentes ou propagados).

  Tudo vem do banco. O mapa mostra só uma amostra das dependências (as com achado e as diretas); o
  inventário completo continua disponível para os agentes pelo MCP.
  """
  import Ecto.Query

  alias App.Findings.Finding
  alias App.Inventory.{Component, Project}
  alias App.Repo

  @os_ecosystems ~w(debian ubuntu alpine system apk deb rpm)
  @map_deps 8
  @list_deps 40
  @severities ~w(critical high medium low info)

  @doc "Aplicações (por ambiente) com inventário, na ordem do mapa: maior risco primeiro."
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

  @doc "Agentes de IA cadastrados (Tokens → Acesso de IA), com o último uso."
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

  # ── montagem ─────────────────────────────────────────────────────────────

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
        name: get_in(snapshot.os, ["name"]) || "Sistema não informado",
        release: get_in(snapshot.os, ["release"]) || "—",
        kernel: get_in(snapshot.os, ["kernel"]) || "—",
        status: if(os_hit?, do: :vulnerable, else: :ok)
      },
      deps: deps.listed,
      deps_total: length(lib_components),
      stations: stations(deps.all, popularity),
      cves: cves,
      findings: reports(cves),
      color: 0
    }
  end

  # Com mais de um ambiente da mesma aplicação, o nome leva o ambiente.
  defp label(project, per_source) do
    if Map.get(per_source, project.source_id, 1) > 1,
      do: "#{project.name} · #{project.environment}",
      else: project.name
  end

  # Link do commit só quando o repositório é conhecido e tem o formato de GitHub/GitLab (/commit/<sha>).
  defp commit_href(%{repository_url: url}, sha) when is_binary(url) and is_binary(sha) do
    case App.Inventory.Source.repository_href(url) do
      nil -> nil
      href -> href |> String.replace_suffix(".git", "") |> Kernel.<>("/commit/" <> sha)
    end
  end

  defp commit_href(_source, _sha), do: nil

  defp stack("elixir"), do: :elixir
  defp stack("react_native"), do: :react_native
  defp stack(_), do: :react

  defp deps(components, by_package) do
    all =
      components
      |> Enum.map(fn c ->
        hits = Map.get(by_package, c.name, [])
        worst = hits |> Enum.map(& &1.severity) |> Enum.sort_by(&(-rank(&1))) |> List.first()

        %{
          name: c.name,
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

  # As estações do mapa: o que tem achado primeiro, depois as dependências diretas. Dentro da linha, em
  # ordem global (mais usadas primeiro) para que o mesmo pacote caia na mesma coluna em linhas vizinhas.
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
      advisory: f.advisory_id || "sem identificador",
      severity: severity,
      package: f.package,
      ecosystem: f.ecosystem,
      installed: f.current_version || f.installed_version,
      fixed_in: f.fixed_in,
      summary: f.title,
      reach: reach_atom(f.reachability),
      evidence: f.evidence || "Análise ainda não executada",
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

  # Alcançável vence; só é "sem caminho" quando todos os achados do pacote forem.
  defp reach_of([]), do: nil

  defp reach_of(hits) do
    states = Enum.map(hits, & &1.reach)

    cond do
      :reachable in states -> :reachable
      Enum.all?(states, &(&1 == :unreachable)) -> :unreachable
      true -> :unknown
    end
  end

  # O que os agentes disseram (recomendação), do mais grave para o menos, só de quem analisou.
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

  defp last_used(nil), do: "nunca usou"

  defp last_used(at) do
    min = minutes_since(at)

    cond do
      min < 1 -> "agora"
      min < 60 -> "há #{min} min"
      min < 1440 -> "há #{div(min, 60)} h"
      true -> "há #{div(min, 1440)} dias"
    end
  end
end
