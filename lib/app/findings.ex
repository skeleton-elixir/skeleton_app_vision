defmodule App.Findings do
  @moduledoc """
  Findings that external agents raise about the applications, and their life cycle.

  The agent does not live in this project: it sends findings over MCP and, the next time, gets back
  what it sent before with the current status. What decides that something was **resolved** is the
  inventory: when an application reports other versions, `reconcile/1` checks every open finding
  against the current snapshot.
  """
  use Gettext, backend: AppWeb.Gettext
  import Ecto.Query

  alias App.Findings.Finding
  alias App.Remediation
  alias App.Inventory.{Component, Project}
  alias App.Repo

  @max_per_submit 100
  @severity_rank %{"critical" => 0, "high" => 1, "medium" => 2, "low" => 3, "info" => 4}

  # ── submission ──────────────────────────────────────────────────────────

  @doc """
  Records an agent's findings. Returns `{:ok, summary}` with the result of each finding
  (`created`, `updated`, `reopened`, `ignored_dismissed`) and `resolved_since_last_report`: what
  was resolved since the last time THIS agent reported on this application.
  """
  def submit(%Project{} = project, agent_name, items) when is_list(items) do
    cond do
      items == [] ->
        {:error, "Send at least one finding."}

      length(items) > @max_per_submit ->
        {:error, "At most #{@max_per_submit} findings per submission."}

      true ->
        do_submit(project, agent_name, items)
    end
  end

  defp do_submit(project, agent_name, items) do
    project = Repo.get!(Project, project.id)
    reconcile(project)
    since = last_report_at(project, agent_name)
    now = now()

    {:ok, results} =
      Repo.transaction(fn -> Enum.map(items, &upsert(project, agent_name, &1, now)) end)

    # Reconcile again: if the agent reported something the inventory already disproves, it finds out.
    reconcile(project)

    # The same vulnerable package in other applications is flagged too.
    propagate_from(project)

    loaded = Enum.map(results, fn %{id: id} = r -> {r, Repo.get!(Finding, id)} end)

    # Active alert: only what was just created and is still open after checking the inventory.
    loaded
    |> Enum.filter(fn {r, finding} -> r.action == "created" and finding.status == "open" end)
    |> Enum.map(&elem(&1, 1))
    |> then(&notify_new(project, &1))

    results =
      Enum.map(loaded, fn {r, finding} ->
        Map.merge(r, %{status: finding.status, current_version: finding.current_version})
      end)

    {:ok,
     %{
       results: results,
       resolved_since_last_report: project |> resolved_since(since) |> Enum.map(&summary/1),
       counts: counts(project)
     }}
  end

  defp upsert(project, agent_name, item, now) do
    attrs = normalize(item)
    key = key(attrs)

    case find_existing(project, key, attrs) do
      nil ->
        finding =
          Repo.insert!(
            struct(
              Finding,
              Map.merge(attrs, %{
                project_id: project.id,
                key: key,
                reported_by: agent_name,
                status: "open",
                first_reported_at: now,
                last_reported_at: now,
                report_count: 1
              })
            )
          )

        %{id: finding.id, key: key, action: "created"}

      %Finding{status: "dismissed"} = existing ->
        %{id: existing.id, key: key, action: "ignored_dismissed"}

      %Finding{status: status} = existing ->
        reopened? = status == "resolved"

        # Fields the agent did not send do not erase what is already there.
        given = Map.reject(attrs, fn {_, v} -> is_nil(v) end)

        changes =
          Map.merge(given, %{
            reported_by: agent_name,
            origin: if(existing.origin == "osv", do: "osv", else: "agent"),
            confidence: "confirmed",
            propagated_from: nil,
            last_reported_at: now,
            report_count: existing.report_count + 1,
            status: "open",
            resolution: nil,
            resolution_note: nil,
            resolved_at: nil,
            resolved_snapshot_id: nil
          })

        changes = Map.merge(changes, merge_ids(existing, attrs))
        existing |> Ecto.Changeset.change(changes) |> Repo.update!()
        %{id: existing.id, key: key, action: if(reopened?, do: "reopened", else: "updated")}
    end
  end

  # The same vulnerability reported under another identifier (CVE vs GHSA) is the same finding.
  defp find_existing(project, key, attrs) do
    Repo.get_by(Finding, project_id: project.id, key: key) || find_by_alias(project, attrs)
  end

  defp find_by_alias(_project, %{aliases: []}), do: nil

  defp find_by_alias(project, attrs) do
    Finding
    |> where(project_id: ^project.id, package: ^attrs.package)
    |> Repo.all()
    |> Enum.find(fn f ->
      (is_nil(f.ecosystem) or is_nil(attrs.ecosystem) or f.ecosystem == attrs.ecosystem) and
        not MapSet.disjoint?(MapSet.new(ids_of(f)), MapSet.new(attrs.aliases))
    end)
  end

  defp ids_of(f), do: Enum.uniq(List.wrap(f.advisory_id) ++ (f.aliases || []))

  # Merges the identifiers and keeps the CVE as the primary one.
  defp merge_ids(existing, attrs) do
    ids = Enum.uniq(ids_of(existing) ++ attrs.aliases)

    %{
      aliases: ids,
      advisory_id: Enum.find(ids, &String.starts_with?(&1, "CVE-")) || List.first(ids)
    }
  end

  defp normalize(item) do
    ids = advisory_ids(item)

    %{
      # prefers the CVE as the main id; the others become aliases
      advisory_id: Enum.find(ids, &String.starts_with?(&1, "CVE-")) || List.first(ids),
      aliases: ids,
      package: item.package |> to_string() |> String.trim(),
      ecosystem: blank_to_nil(item[:ecosystem]),
      installed_version: item.installed_version |> to_string() |> String.trim(),
      fixed_in: blank_to_nil(item[:fixed_in]),
      affected_from: blank_to_nil(item[:affected_from]),
      severity: item.severity,
      title: item.title,
      detail: item[:detail],
      recommendation: item[:recommendation],
      reachability: item[:reachability],
      evidence: item[:evidence]
    }
  end

  # Every identifier of the same vulnerability (CVE, GHSA, OSV...), normalized.
  defp advisory_ids(item) do
    ([item[:advisory_id]] ++ List.wrap(item[:aliases]))
    |> Enum.map(&blank_to_nil/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&String.upcase/1)
    |> Enum.uniq()
  end

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(value) do
    case value |> to_string() |> String.trim() do
      "" -> nil
      v -> v
    end
  end

  defp key(attrs), do: "#{attrs.advisory_id || "-"}|#{attrs.ecosystem || "-"}|#{attrs.package}"

  # ── official advisories (OSV) ──────────────────────────────────────────

  @doc """
  Syncs an application's `osv` findings with the current result of the advisory match.

  Creates the missing ones and reopens resolved ones that came back. Leaves alone what an agent wrote and
  what was dismissed. `osv` findings no longer in the result are resolved.
  """
  def record_advisories(%Project{} = project, items) do
    now = now()

    {:ok, {seen, new}} =
      Repo.transaction(fn ->
        Enum.reduce(items, {MapSet.new(), []}, fn item, {seen, new} ->
          {finding, created?} = record_advisory(project, normalize(item), now)
          {MapSet.put(seen, finding.id), if(created?, do: [finding | new], else: new)}
        end)
      end)

    Finding
    |> where(project_id: ^project.id, status: "open", origin: "osv")
    |> Repo.all()
    |> Enum.reject(&MapSet.member?(seen, &1.id))
    |> Enum.each(
      &resolve(
        &1,
        project,
        "auto_version_changed",
        nil,
        gettext("The installed version is no longer covered by the advisory.")
      )
    )

    notify_new(project, new)
    length(new)
  end

  defp record_advisory(project, attrs, now) do
    key = key(attrs)
    seen = %{last_reported_at: now, current_version: attrs.installed_version}

    case find_existing(project, key, attrs) do
      nil ->
        finding =
          Repo.insert!(
            struct(
              Finding,
              Map.merge(attrs, %{
                project_id: project.id,
                key: key,
                reported_by: "osv.dev",
                origin: "osv",
                status: "open",
                first_reported_at: now,
                last_reported_at: now,
                report_count: 1
              })
              |> Map.merge(known_solution(key))
            )
          )

        {finding, true}

      %Finding{origin: "osv", status: "resolved"} = existing ->
        changes =
          Map.merge(attrs, %{
            status: "open",
            resolution: nil,
            resolution_note: nil,
            resolved_at: nil,
            resolved_snapshot_id: nil,
            last_reported_at: now
          })

        {existing |> Ecto.Changeset.change(changes) |> Repo.update!(), true}

      %Finding{origin: "osv"} = existing ->
        # Only the advisory's facts: what an agent added (analysis, recommendation) stays.
        changes = Map.merge(Map.take(attrs, [:installed_version, :fixed_in, :aliases]), seen)
        {existing |> Ecto.Changeset.change(changes) |> Repo.update!(), false}

      existing ->
        {existing, false}
    end
  end

  # ── how to fix (written by an agent) ───────────────────────────────────

  @doc "Saves the solution on the finding and on the matching ones (same vulnerability and package) in other applications."
  def save_solution(%Finding{} = finding, agent_name, solution) do
    set = [
      solution: solution,
      solution_by: agent_name,
      solution_at: DateTime.truncate(now(), :second)
    ]

    {total, _} = Finding |> where(key: ^finding.key) |> Repo.update_all(set: set)
    {:ok, get!(finding.id), total}
  end

  # Whoever shows up later is born with the known solution.
  defp known_solution(key) do
    Finding
    |> where([f], f.key == ^key and not is_nil(f.solution))
    |> order_by(desc: :solution_at)
    |> limit(1)
    |> select([f], map(f, [:solution, :solution_by, :solution_at]))
    |> Repo.one() || %{}
  end

  # ── propagation across applications ────────────────────────────────────

  @doc """
  Flags, in every other application (and environment) using the same package, what an agent has already
  confirmed in one of them. The search starts from the `open` findings written by agents (`origin: "agent"`):

  - **same version** reported → propagated finding with `exact` confidence;
  - **version below the fixed one** (and, if the agent gave `affected_from`, at or above it) → `probable`.

  Latecomers are included too: `propagate_to/1` runs on every new inventory. It never touches a finding
  already present in the target application (open, resolved or dismissed). Reachability is not propagated:
  the finding is created without analysis so the agent confirms it app by app.
  """
  def propagate_from(%Project{} = source_project) do
    sources =
      Finding
      |> where(
        [f],
        f.project_id == ^source_project.id and f.status == "open" and f.origin == "agent"
      )
      |> Repo.all()

    if sources == [] do
      0
    else
      Project
      |> where([p], p.id != ^source_project.id and not is_nil(p.current_snapshot_id))
      |> Repo.all()
      |> Enum.map(&propagate_findings(&1, sources, source_project))
      |> Enum.sum()
    end
  end

  @doc "Checks a new inventory against the agents' open findings in the other applications."
  def propagate_to(%Project{} = target) do
    target = Repo.get!(Project, target.id)

    if target.current_snapshot_id do
      Finding
      |> where([f], f.project_id != ^target.id and f.status == "open" and f.origin == "agent")
      |> Repo.all()
      |> Enum.group_by(& &1.project_id)
      |> Enum.map(fn {project_id, findings} ->
        propagate_findings(target, findings, Repo.get!(Project, project_id))
      end)
      |> Enum.sum()
    else
      0
    end
  end

  defp propagate_findings(target, findings, from_project) do
    components = Component |> where(snapshot_id: ^target.current_snapshot_id) |> Repo.all()
    label = "#{from_project.name} (#{from_project.environment})"
    now = now()

    created =
      findings
      |> Enum.map(fn finding ->
        with {confidence, version} when not is_nil(confidence) <-
               affected_version(finding, components),
             nil <- existing_for(target, finding) do
          Repo.insert!(%Finding{
            solution: finding.solution,
            solution_by: finding.solution_by,
            solution_at: finding.solution_at,
            project_id: target.id,
            key: finding.key,
            reported_by: "skeleton-app-vision",
            origin: "propagated",
            confidence: confidence,
            propagated_from: label,
            advisory_id: finding.advisory_id,
            aliases: finding.aliases,
            package: finding.package,
            ecosystem: finding.ecosystem,
            installed_version: version,
            fixed_in: finding.fixed_in,
            affected_from: finding.affected_from,
            severity: finding.severity,
            title: finding.title,
            detail: finding.detail,
            recommendation: finding.recommendation,
            status: "open",
            first_reported_at: now,
            last_reported_at: now,
            report_count: 1
          })
        else
          _ -> nil
        end
      end)
      |> Enum.reject(&is_nil/1)

    notify_new(target, created)
    length(created)
  end

  # One alert per application per submission: at most 5 lines, and only critical or high.
  defp notify_new(project, findings) do
    important = Enum.filter(findings, &(&1.severity in ~w(critical high)))

    if important != [] and project.notify and App.Settings.notify_findings?() do
      label = "#{project.name} (#{project.environment})"
      shown = important |> Enum.sort_by(&Map.get(@severity_rank, &1.severity, 9)) |> Enum.take(5)
      more = length(important) - length(shown)

      lines =
        Enum.map(shown, fn f ->
          fix =
            if f.fixed_in, do: gettext(", fixed in %{version}", version: f.fixed_in), else: ""

          from =
            if f.origin == "propagated" do
              confidence =
                if f.confidence == "exact",
                  do: gettext("same version"),
                  else: gettext("probable")

              " " <>
                gettext("[propagated from %{source}, %{confidence}]",
                  source: f.propagated_from,
                  confidence: confidence
                )
            else
              ""
            end

          advisory = f.advisory_id || gettext("no CVE")

          "• #{String.upcase(f.severity)}: #{f.package} #{f.installed_version}#{fix}. #{advisory} — #{f.title}#{from}"
        end)

      extra = if more > 0, do: [gettext("… and %{count} more", count: more)], else: []

      count = length(important)

      header =
        "🔴 " <>
          ngettext("%{count} new finding in %{label}", "%{count} new findings in %{label}", count,
            label: label
          )

      App.Notifier.notify(
        Enum.join([header | lines] ++ extra ++ ["#{AppWeb.Endpoint.url()}/findings"], "\n")
      )
    end

    :ok
  end

  # {confidence, version found}; `{nil, nil}` when the application is not affected.
  defp affected_version(finding, components) do
    candidates =
      Enum.filter(components, fn c ->
        c.name == finding.package and
          (is_nil(finding.ecosystem) or c.ecosystem == finding.ecosystem)
      end)

    exact = Enum.find(candidates, &(&1.version == finding.installed_version))

    probable =
      Enum.find(candidates, fn c ->
        below?(c.version, finding.fixed_in) and not below?(c.version, finding.affected_from)
      end)

    cond do
      exact -> {"exact", exact.version}
      probable -> {"probable", probable.version}
      true -> {nil, nil}
    end
  end

  # Only claims "below" when the two versions can be compared.
  defp below?(_version, nil), do: false

  defp below?(version, limit) do
    with {:ok, a} <- parse_version(version), {:ok, b} <- parse_version(limit) do
      Version.compare(a, b) == :lt
    else
      _ -> false
    end
  end

  defp existing_for(target, finding) do
    Repo.get_by(Finding, project_id: target.id, key: finding.key) ||
      find_by_alias(target, %{
        package: finding.package,
        ecosystem: finding.ecosystem,
        aliases: finding.aliases || []
      })
  end

  # ── reconciliation with the inventory ──────────────────────────────────

  @doc """
  Checks the open findings against the application's current snapshot:

  - package gone → resolved (`auto_package_removed`);
  - the reported version is no longer there and the new one is already >= `fixed_in` (or there is no
    `fixed_in`) → resolved (`auto_version_changed`);
  - version changed but still below `fixed_in` → stays open, with `current_version` updated.
  """
  def reconcile(%Project{} = project) do
    project = Repo.get!(Project, project.id)

    components =
      if project.current_snapshot_id do
        Component |> where(snapshot_id: ^project.current_snapshot_id) |> Repo.all()
      else
        []
      end

    # Without an inventory nothing can be claimed: never resolve blindly.
    if project.current_snapshot_id do
      Finding
      |> where(project_id: ^project.id, status: "open")
      |> where([f], f.origin != "osv")
      |> Repo.all()
      |> Enum.each(&reconcile_one(&1, components, project))
    end

    :ok
  end

  defp reconcile_one(finding, components, project) do
    candidates =
      Enum.filter(components, fn c ->
        c.name == finding.package and
          (is_nil(finding.ecosystem) or c.ecosystem == finding.ecosystem)
      end)

    cond do
      candidates == [] ->
        resolve(
          finding,
          project,
          "auto_package_removed",
          nil,
          gettext("The package is no longer in the inventory.")
        )

      Enum.any?(candidates, &(&1.version == finding.installed_version)) ->
        update_current(finding, finding.installed_version)

      true ->
        new_version = candidates |> Enum.map(& &1.version) |> Enum.max_by(&sort_key/1)

        if still_vulnerable?(new_version, finding.fixed_in) do
          update_current(finding, new_version)
        else
          resolve(
            finding,
            project,
            "auto_version_changed",
            new_version,
            gettext("The version went from %{from} to %{to}.",
              from: finding.installed_version,
              to: new_version
            )
          )
        end
    end
  end

  defp update_current(%{current_version: version} = finding, version), do: finding

  defp update_current(finding, version),
    do: finding |> Ecto.Changeset.change(current_version: version) |> Repo.update!()

  defp resolve(finding, project, resolution, version, note) do
    finding
    |> Ecto.Changeset.change(
      status: "resolved",
      resolution: resolution,
      resolution_note: note,
      current_version: version || finding.current_version,
      resolved_at: now(),
      resolved_snapshot_id: project.current_snapshot_id
    )
    |> Repo.update!()
  end

  # Still vulnerable only when we can compare and the new version is lower than the fixed one.
  defp still_vulnerable?(_new, nil), do: false

  defp still_vulnerable?(new, fixed_in) do
    with {:ok, a} <- parse_version(new), {:ok, b} <- parse_version(fixed_in) do
      Version.compare(a, b) == :lt
    else
      _ -> false
    end
  end

  defp sort_key(version) do
    case parse_version(version) do
      {:ok, v} -> {1, v.major, v.minor, v.patch}
      :error -> {0, 0, 0, 0}
    end
  end

  # "1.16", "v2.3.1", "1.7.2-rc.1" → lenient Version (padded with .0).
  defp parse_version(text) when is_binary(text) do
    case Regex.run(~r/^v?(\d+)(?:\.(\d+))?(?:\.(\d+))?/, String.trim(text)) do
      [_, major | rest] ->
        [minor, patch] =
          (rest ++ ["0", "0"])
          |> Enum.take(2)
          |> Enum.map(&if(&1 in [nil, ""], do: "0", else: &1))

        Version.parse("#{major}.#{minor}.#{patch}")

      _ ->
        :error
    end
  end

  defp parse_version(_), do: :error

  # ── queries ────────────────────────────────────────────────────────────

  @doc "Findings of an application (reconciled). `status`: `nil` (all), `\"open\"`, `\"resolved\"` or `\"dismissed\"`."
  def list(%Project{} = project, status \\ nil) do
    reconcile(project)

    Finding
    |> where(project_id: ^project.id)
    |> then(fn q -> if status, do: where(q, status: ^status), else: q end)
    |> Repo.all()
    |> Enum.sort_by(
      &{status_rank(&1.status), Map.get(@severity_rank, &1.severity, 9), &1.package}
    )
    |> with_fix(%{project.id => Repo.get!(Project, project.id)})
  end

  # "How to fix", computed on read from each application's current inventory.
  defp with_fix(findings, projects) do
    ids =
      for f <- findings,
          p = projects[f.project_id],
          p.current_snapshot_id,
          uniq: true,
          do: p.current_snapshot_id

    components =
      Component
      |> where([c], c.snapshot_id in ^ids)
      |> Repo.all()
      |> Enum.group_by(& &1.snapshot_id)

    Enum.map(findings, fn
      %Finding{status: "open"} = f ->
        snapshot = projects[f.project_id] && projects[f.project_id].current_snapshot_id
        %{f | how_to_fix: Remediation.for_finding(f, Map.get(components, snapshot, []))}

      f ->
        f
    end)
  end

  def get(%Project{} = project, id), do: Repo.get_by(Finding, project_id: project.id, id: id)

  @doc """
  Findings of all applications, for the findings screen. Options: `:status` (default `"open"`) and
  `:project_id`. Each finding carries `project_label` ("application (environment)"). Reconciles first, so
  the status reflects the current inventory.
  """
  def list_all(opts \\ []) do
    status = Keyword.get(opts, :status, "open")
    project_id = Keyword.get(opts, :project_id)
    projects = Project |> Repo.all() |> Map.new(&{&1.id, &1})

    projects
    |> Map.values()
    |> Enum.filter(&(is_nil(project_id) or &1.id == project_id))
    |> Enum.each(&reconcile/1)

    Finding
    |> where(status: ^status)
    |> then(fn q -> if project_id, do: where(q, project_id: ^project_id), else: q end)
    |> Repo.all()
    |> Enum.map(fn f ->
      %{f | project_label: project_label(Map.get(projects, f.project_id))}
    end)
    |> sort_all(status)
    |> with_fix(projects)
  end

  defp sort_all(findings, "open") do
    Enum.sort_by(
      findings,
      &{Map.get(@severity_rank, &1.severity, 9), &1.package, &1.project_label}
    )
  end

  defp sort_all(findings, _status) do
    Enum.sort_by(findings, &(&1.resolved_at || &1.updated_at), {:desc, DateTime})
  end

  defp project_label(nil), do: gettext("removed application")
  defp project_label(project), do: "#{project.name} (#{project.environment})"

  @doc "Number of findings per status, overall or for one application."
  def counts_all(project_id \\ nil) do
    Finding
    |> then(fn q -> if project_id, do: where(q, project_id: ^project_id), else: q end)
    |> group_by(:status)
    |> select([f], {f.status, count(f.id)})
    |> Repo.all()
    |> Map.new()
    |> then(&Map.merge(%{"open" => 0, "resolved" => 0, "dismissed" => 0}, &1))
  end

  @doc """
  Reopens a dismissed finding (a person's decision). Only for dismissed ones: what the inventory resolved
  reopens by itself if the vulnerable version comes back.
  """
  def reopen(%Finding{status: "dismissed"} = finding) do
    finding
    |> Ecto.Changeset.change(
      status: "open",
      resolution: nil,
      resolution_note: nil,
      resolved_at: nil,
      resolved_snapshot_id: nil
    )
    |> Repo.update()
  end

  def reopen(%Finding{}), do: {:error, :not_dismissed}

  def get!(id), do: Repo.get!(Finding, id)

  @doc "Dismisses a finding (false positive, accepted risk...). The reason is required."
  def dismiss(%Finding{} = finding, agent_name, reason) do
    finding
    |> Ecto.Changeset.change(
      status: "dismissed",
      resolution: "dismissed_by_agent",
      resolution_note: "#{agent_name}: #{reason}",
      resolved_at: now()
    )
    |> Repo.update()
  end

  defp resolved_since(project, since) do
    Finding
    |> where(project_id: ^project.id, status: "resolved")
    |> then(fn q -> if since, do: where(q, [f], f.resolved_at > ^since), else: q end)
    |> order_by(:resolved_at)
    |> Repo.all()
  end

  defp last_report_at(project, agent_name) do
    Repo.one(
      from f in Finding,
        where: f.project_id == ^project.id and f.reported_by == ^agent_name,
        select: max(f.last_reported_at)
    )
  end

  defp counts(project) do
    Finding
    |> where(project_id: ^project.id)
    |> group_by(:status)
    |> select([f], {f.status, count(f.id)})
    |> Repo.all()
    |> Map.new()
    |> then(&Map.merge(%{"open" => 0, "resolved" => 0, "dismissed" => 0}, &1))
  end

  @doc "Compact form of a finding, for the agent to compare with what it sent before."
  def summary(%Finding{} = f) do
    %{
      id: f.id,
      status: f.status,
      severity: f.severity,
      title: f.title,
      advisory_id: f.advisory_id,
      aliases: f.aliases || [],
      package: f.package,
      ecosystem: f.ecosystem,
      reported_version: f.installed_version,
      current_version: f.current_version || f.installed_version,
      fixed_in: f.fixed_in,
      affected_from: f.affected_from,
      origin: f.origin,
      confidence: f.confidence,
      propagated_from: f.propagated_from,
      recommendation: f.recommendation,
      how_to_fix: f.how_to_fix,
      solution: f.solution,
      solution_by: f.solution_by,
      reachability: f.reachability,
      reported_by: f.reported_by,
      first_reported_at: f.first_reported_at,
      last_reported_at: f.last_reported_at,
      report_count: f.report_count,
      resolution: f.resolution,
      resolution_note: f.resolution_note,
      resolved_at: f.resolved_at
    }
  end

  defp status_rank("open"), do: 0
  defp status_rank("resolved"), do: 1
  defp status_rank(_), do: 2

  # microseconds: reporting and resolving within the same second needs a defined order
  defp now, do: DateTime.utc_now()
end
