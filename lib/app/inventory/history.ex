defmodule App.Inventory.History do
  @moduledoc """
  What changed in each environment, and how it was before. Changes older than
  `App.Settings.history_days/0` are removed together with the snapshots nobody needs anymore.
  """
  import Ecto.Query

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

  @doc "Removes expired changes and the snapshots that are neither current nor part of the history."
  def prune(%Project{id: project_id}) do
    cutoff = cutoff()
    changes = where(Change, [c], c.project_id == ^project_id)

    changes |> where([c], c.changed_at < ^cutoff) |> Repo.delete_all()

    current = Repo.get!(Project, project_id).current_snapshot_id

    kept =
      changes
      |> select([c], {c.snapshot_id, c.previous_snapshot_id})
      |> Repo.all()
      |> Enum.flat_map(&Tuple.to_list/1)
      |> Enum.concat([current])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    Snapshot
    |> where([s], s.project_id == ^project_id and s.id not in ^kept)
    |> Repo.delete_all()
    |> elem(0)
  end

  @doc "Changes of an environment still inside the retention period, newest first, with their diff."
  def list(project_id) do
    Change
    |> where([c], c.project_id == ^project_id and c.changed_at >= ^cutoff())
    |> order_by([c], desc: c.changed_at, desc: fragment("rowid"))
    |> preload(snapshot: :components, previous_snapshot: :components)
    |> Repo.all()
    |> Enum.map(fn change ->
      %{
        id: change.id,
        changed_at: change.changed_at,
        git_sha: change.snapshot.git_sha,
        previous_id: change.previous_snapshot_id,
        diff: change.previous_snapshot && diff(change.previous_snapshot, change.snapshot)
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

  defp cutoff,
    do:
      DateTime.utc_now()
      |> DateTime.add(-Settings.history_days(), :day)
      |> DateTime.truncate(:second)
end
