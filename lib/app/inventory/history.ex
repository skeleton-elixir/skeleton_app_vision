defmodule App.Inventory.History do
  @moduledoc """
  The versions of each environment: what changed, how it was before and which vulnerabilities each
  one had. A version is created when the inventory changes. Only the newest
  `App.Settings.history_versions/0` are kept, and any old one can be deleted.
  """
  import Ecto.Query

  alias App.Findings.Finding
  alias App.Inventory.{Change, Component, Project, Snapshot}
  alias App.{Repo, Settings}

  @doc "Records that the environment moved from `previous_id` to `snapshot_id`."
  def record(%Project{} = project, snapshot_id, previous_id, at) do
    if snapshot_id != previous_id do
      Repo.insert!(%Change{
        project_id: project.id,
        snapshot_id: snapshot_id,
        previous_snapshot_id: previous_id,
        changed_at: at
      })
    end

    :ok
  end

  @doc "Removes the versions above the limit and the snapshots nobody needs anymore."
  def prune(%Project{id: project_id}) do
    old = project_id |> changes() |> Enum.drop(Settings.history_versions()) |> Enum.map(& &1.id)
    Change |> where([c], c.id in ^old) |> Repo.delete_all()
    delete_orphans(project_id)
  end

  @doc """
  Deletes one version. The newest one is what is running now, so it cannot be deleted.
  Returns `:ok`, `{:error, :current}` or `{:error, :not_found}`.
  """
  def delete(project_id, change_id) do
    list = changes(project_id)

    case Enum.find_index(list, &(&1.id == change_id)) do
      nil ->
        {:error, :not_found}

      0 ->
        {:error, :current}

      index ->
        change = Enum.at(list, index)
        newer = Enum.at(list, index - 1)

        {:ok, _} =
          Repo.transaction(fn ->
            # The next version is now compared with the one before the deleted one.
            newer
            |> Ecto.Changeset.change(previous_snapshot_id: change.previous_snapshot_id)
            |> Repo.update!()

            Repo.delete!(change)
            delete_orphans(project_id)
          end)

        :ok
    end
  end

  @doc """
  Records, on a snapshot, the findings still open that match its packages. Without findings and without
  a check nothing is written: "not recorded" is different from "no vulnerabilities".
  """
  def capture(%Project{} = project, snapshot_id) do
    with %Snapshot{} = snapshot <- snapshot_id && Repo.get(Snapshot, snapshot_id) do
      found = open_vulnerabilities(project.id, snapshot)

      if found != [] or snapshot.checked_at do
        snapshot |> Ecto.Changeset.change(vulnerabilities: found) |> Repo.update!()
      end
    end

    :ok
  end

  @doc "Versions of an environment, newest first, with their diff and vulnerabilities."
  def list(project_id) do
    current = Repo.get!(Project, project_id).current_snapshot_id

    Change
    |> where([c], c.project_id == ^project_id)
    |> newest_first()
    |> limit(^Settings.history_versions())
    |> preload(snapshot: :components, previous_snapshot: :components)
    |> Repo.all()
    |> Enum.with_index()
    |> Enum.map(fn {change, index} ->
      vulnerabilities = vulnerabilities(change.snapshot, current)
      before = change.previous_snapshot && vulnerabilities(change.previous_snapshot, current)

      %{
        id: change.id,
        current?: index == 0,
        changed_at: change.changed_at,
        git_sha: change.snapshot.git_sha,
        previous_id: change.previous_snapshot_id,
        diff: change.previous_snapshot && diff(change.previous_snapshot, change.snapshot),
        vulnerabilities: vulnerabilities,
        gone: compare(before, vulnerabilities),
        new: compare(vulnerabilities, before)
      }
    end)
  end

  @doc "Every package of a past snapshot of the environment, sorted."
  def packages(project_id, snapshot_id) do
    # No join: this version of ecto_sqlite3 cannot build them.
    if Repo.exists?(where(Snapshot, id: ^snapshot_id, project_id: ^project_id)) do
      Component
      |> where(snapshot_id: ^snapshot_id)
      |> order_by([c], [c.ecosystem, c.name, c.version])
      |> Repo.all()
    else
      []
    end
  end

  @doc "`%{added: [], removed: [], changed: []}` between two snapshots (components preloaded)."
  def diff(%Snapshot{} = old, %Snapshot{} = new) do
    before = versions(old)
    now = versions(new)

    %{
      added: for({key, v} <- Enum.sort(now), not is_map_key(before, key), do: {key, v}),
      removed: for({key, v} <- Enum.sort(before), not is_map_key(now, key), do: {key, v}),
      changed:
        for(
          {key, v} <- Enum.sort(now),
          is_map_key(before, key) and before[key] != v,
          do: {key, before[key], v}
        )
    }
  end

  # Runtime and operating system count as packages too: upgrading OTP or the image is a change.
  defp versions(snapshot) do
    runtime = Enum.map(snapshot.runtime, &{{"runtime", &1["name"]}, &1["version"]})
    os = snapshot.os || %{}

    system =
      case os["name"] || os["id"] do
        nil -> []
        name -> [{{"system", name}, os["version"] || os["version_id"]}]
      end

    snapshot.components
    |> Enum.map(&{{&1.ecosystem, &1.name}, &1.version})
    |> Enum.concat(runtime ++ system)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {key, list} -> {key, list |> Enum.sort() |> Enum.uniq() |> Enum.join(", ")} end)
  end

  # The running version is read live; the others, from what was recorded on them.
  defp vulnerabilities(%Snapshot{id: id} = snapshot, id) do
    found = open_vulnerabilities(snapshot.project_id, snapshot)
    if found != [] or snapshot.checked_at, do: found
  end

  defp vulnerabilities(snapshot, _current), do: snapshot.vulnerabilities

  defp open_vulnerabilities(project_id, snapshot) do
    components = Component |> where(snapshot_id: ^snapshot.id) |> Repo.all()

    installed =
      MapSet.new(
        Enum.map(components, &{&1.ecosystem, &1.name, &1.version}) ++
          Enum.map(snapshot.runtime, &{"runtime", &1["name"], &1["version"]})
      )

    Finding
    |> where(project_id: ^project_id, status: "open")
    |> Repo.all()
    |> Enum.filter(fn finding ->
      version = finding.current_version || finding.installed_version

      Enum.any?(installed, fn {ecosystem, name, v} ->
        name == finding.package and v == version and finding.ecosystem in [nil, ecosystem]
      end)
    end)
    |> Enum.map(fn f ->
      %{
        "advisory_id" => f.advisory_id,
        "package" => f.package,
        "ecosystem" => f.ecosystem,
        "version" => f.current_version || f.installed_version,
        "fixed_in" => f.fixed_in,
        "severity" => f.severity,
        "title" => f.title
      }
    end)
    |> Enum.sort_by(&{severity_rank(&1["severity"]), &1["package"], &1["advisory_id"]})
  end

  defp severity_rank(severity),
    do: Enum.find_index(Finding.severities(), &(&1 == severity)) || 9

  # What is in `list` and not in `other`; nothing can be said when one of them was not recorded.
  defp compare(nil, _), do: []
  defp compare(_, nil), do: []

  defp compare(list, other) do
    keys = MapSet.new(other, &identity/1)
    Enum.reject(list, &MapSet.member?(keys, identity(&1)))
  end

  defp identity(v), do: {v["advisory_id"] || v["title"], v["ecosystem"], v["package"]}

  defp changes(project_id),
    do: Change |> where([c], c.project_id == ^project_id) |> newest_first() |> Repo.all()

  defp newest_first(query), do: order_by(query, [c], desc: c.changed_at, desc: fragment("rowid"))

  defp delete_orphans(project_id) do
    current = Repo.get!(Project, project_id).current_snapshot_id

    kept =
      Change
      |> where([c], c.project_id == ^project_id)
      |> select([c], c.snapshot_id)
      |> Repo.all()
      |> Enum.concat([current])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    Snapshot
    |> where([s], s.project_id == ^project_id and s.id not in ^kept)
    |> Repo.delete_all()
    |> elem(0)
  end
end
