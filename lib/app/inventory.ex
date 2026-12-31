defmodule App.Inventory do
  @moduledoc """
  Inventory context: monitored applications, what each one was running when it
  was deployed (snapshots) and the components of each snapshot.
  """
  import Ecto.Query

  alias App.Inventory.{Component, Fingerprint, History, Parts, Payload, Project, Snapshot, Source}
  alias App.Repo

  @token_prefix "avt_"

  # ── applications (token) ────────────────────────────────────────────────

  @doc """
  Registers an application (name + stack) and returns `{:ok, source, token}`. The plain-text token
  appears only here; the database keeps only the hash. Environments are created when the lib reports.
  """
  def create_source(attrs) do
    token = generate_token()

    changeset =
      %Source{}
      |> Source.changeset(attrs)
      |> Ecto.Changeset.change(
        token_hash: hash_token(token),
        token_prefix: String.slice(token, 0, 8)
      )

    case Repo.insert(changeset) do
      {:ok, source} -> {:ok, source, token}
      {:error, changeset} -> {:error, changeset}
    end
  end

  def change_source(%Source{} = source \\ %Source{}, attrs \\ %{}),
    do: Source.changeset(source, attrs)

  def get_source!(id), do: Repo.get!(Source, id)

  @doc "Applications whose repository is `url` (however it is written), with their environments."
  def find_sources_by_repository(url) do
    case Source.repository_key(url) do
      nil -> []
      key -> Enum.filter(list_sources(), &(Source.repository_key(&1.repository_url) == key))
    end
  end

  @doc "Saves (or clears, with `\"\"`) the application's repository link."
  def update_source_repository(%Source{} = source, url) do
    source |> Source.repository_changeset(%{repository_url: url}) |> Repo.update()
  end

  def get_source_with_projects!(id) do
    projects = from(p in Project, order_by: p.environment)
    Source |> preload(projects: ^projects) |> Repo.get!(id)
  end

  def get_source_by_token(token) when is_binary(token),
    do: Repo.get_by(Source, token_hash: hash_token(token))

  def get_source_by_token(_), do: nil

  @doc "Registered applications, with the environments that have reported."
  def list_sources do
    projects = from(p in Project, order_by: p.environment)
    Source |> order_by(:name) |> preload(projects: ^projects) |> Repo.all()
  end

  @doc """
  Generates a new token for the application. The old one stops working immediately (the libs need the new one).
  Returns `{:ok, source, token}`; the plain text only exists here.
  """
  def rotate_source_token(%Source{} = source) do
    token = generate_token()

    {:ok, source} =
      source
      |> Ecto.Changeset.change(
        token_hash: hash_token(token),
        token_prefix: String.slice(token, 0, 8)
      )
      |> Repo.update()

    {:ok, source, token}
  end

  @doc "Deletes the application with all its environments, snapshots, components and findings."
  def delete_source(%Source{} = source), do: Repo.delete(source)

  # ── environments ────────────────────────────────────────────────────────

  @max_environments 10

  @doc """
  An application's environment: returns the existing one or creates it. A token may have at most
  #{@max_environments} environments (so a wrong value in the lib cannot create environments endlessly).
  """
  def ensure_project(%Source{} = source, environment) do
    case Project.normalize_environment(environment) do
      nil -> {:error, :invalid_environment}
      env -> find_or_create_project(source, env)
    end
  end

  defp find_or_create_project(source, env) do
    case Repo.get_by(Project, source_id: source.id, environment: env) do
      %Project{} = project ->
        {:ok, project}

      nil ->
        if Repo.aggregate(from(p in Project, where: p.source_id == ^source.id), :count) >=
             @max_environments do
          {:error, :too_many_environments}
        else
          Repo.insert(
            %Project{
              source_id: source.id,
              name: source.name,
              stack: source.stack,
              environment: env,
              notify: Project.notify_by_default?(env)
            },
            on_conflict: :nothing,
            conflict_target: [:source_id, :environment]
          )

          {:ok, Repo.get_by!(Project, source_id: source.id, environment: env)}
        end
    end
  end

  def get_project!(id), do: Repo.get!(Project, id)

  @doc "Turns an environment's alerts (silence and new-finding alerts) on or off."
  def set_project_notify(%Project{} = project, notify) when is_boolean(notify) do
    project |> Ecto.Changeset.change(notify: notify, stale_notified_at: nil) |> Repo.update()
  end

  def list_projects do
    Project
    |> order_by([:name, :environment])
    |> preload([:current_snapshot, :source])
    |> Repo.all()
  end

  defp generate_token,
    do: @token_prefix <> Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)

  defp hash_token(token), do: :crypto.hash(:sha256, token) |> Base.encode16(case: :lower)

  # ── snapshots ───────────────────────────────────────────────────────────

  @doc """
  Records the inventory a lib sends when the app is deployed.

  Returns `{:ok, {snapshot, :new | :unchanged}}`. If the fingerprint already exists it does not
  duplicate components: it only updates when it started and when it was seen.
  """
  def record_snapshot(%Project{} = project, params) do
    with {:ok, payload} <- Payload.parse(params) do
      do_record(project, payload)
    end
  end

  @doc """
  Entry point of the ingestion route: the token identifies the application and the payload's `environment`
  (default `production`) says which environment the inventory belongs to. A new one is created on the spot.

  Returns `{:ok, project, {snapshot, :new | :unchanged}}`, `{:error, %{field => [messages]}}` or
  `{:error, :invalid_environment | :too_many_environments}`.
  """
  def ingest(%Source{} = source, params) do
    with {:ok, payload} <- Payload.parse(params),
         {:ok, project} <- ensure_project(source, payload.environment),
         {:ok, result} <- do_record(project, payload) do
      {:ok, project, result}
    end
  end

  defp do_record(project, payload) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.transaction(fn ->
      # Read again: the struct received may be from before an earlier report.
      current = Repo.get!(Project, project.id)
      {payload, reported} = Parts.merge(current, payload)
      fingerprint = Fingerprint.compute(payload)

      {snapshot, status} =
        case Repo.get_by(Snapshot, project_id: project.id, fingerprint: fingerprint) do
          nil -> {insert_snapshot(project, payload, fingerprint, now), :new}
          existing -> {touch_snapshot(existing, payload, now), :unchanged}
        end

      previous_id = current.current_snapshot_id

      # Freeze the outgoing version before anything is reconciled against the new one.
      if previous_id != snapshot.id, do: History.capture(project, previous_id)

      History.record(project, snapshot.id, previous_id, now)

      Project
      |> Repo.get!(project.id)
      |> Ecto.Changeset.change(
        current_snapshot_id: snapshot.id,
        last_seen_at: now,
        stale_notified_at: nil
      )
      |> Repo.update!()

      # The lib sends this back in its heartbeat: it is what that lib said, not the sum.
      {%{snapshot | reported_fingerprint: reported}, status}
    end)
    |> tap(fn
      {:ok, _} -> History.prune(project)
      _ -> :ok
    end)
  end

  defp insert_snapshot(project, payload, fingerprint, now) do
    snapshot =
      Repo.insert!(%Snapshot{
        project_id: project.id,
        fingerprint: fingerprint,
        lib_name: payload.lib["name"],
        lib_version: payload.lib["version"],
        started_at: payload.started_at || now,
        received_at: now,
        git_sha: payload.git_sha,
        os: payload.os,
        runtime: payload.runtime
      })

    payload.components
    |> Enum.map(&Map.merge(&1, %{id: Ecto.UUID.generate(), snapshot_id: snapshot.id}))
    |> Enum.chunk_every(500)
    |> Enum.each(&Repo.insert_all(Component, &1))

    snapshot
  end

  defp touch_snapshot(snapshot, payload, now) do
    snapshot
    |> Ecto.Changeset.change(
      started_at: payload.started_at || now,
      received_at: now,
      git_sha: payload.git_sha || snapshot.git_sha
    )
    |> Repo.update!()
  end

  @doc """
  Heartbeat. Returns `:ok` if the fingerprint matches the current snapshot, or
  `:resend` if the server does not know this inventory and the lib must send it again.
  """
  def heartbeat(%Project{} = project, fingerprint) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    project
    |> Ecto.Changeset.change(last_seen_at: now, stale_notified_at: nil)
    |> Repo.update!()

    current =
      if project.current_snapshot_id do
        Repo.one(
          from s in Snapshot, where: s.id == ^project.current_snapshot_id, select: s.fingerprint
        )
      end

    known? =
      is_binary(fingerprint) and
        (fingerprint == current or Parts.known?(project, fingerprint))

    if known?, do: :ok, else: :resend
  end

  @doc """
  Heartbeat by the application token: `environment` says which environment is alive. An environment the
  server does not know asks for the inventory to be sent again (which creates it).
  """
  def heartbeat_for_source(%Source{} = source, environment, fingerprint) do
    with env when is_binary(env) <- Project.normalize_environment(environment),
         %Project{} = project <- Repo.get_by(Project, source_id: source.id, environment: env) do
      heartbeat(project, fingerprint)
    else
      _ -> :resend
    end
  end

  def current_snapshot(%Project{current_snapshot_id: nil}), do: nil

  def current_snapshot(%Project{} = project) do
    Snapshot
    |> where(id: ^project.current_snapshot_id)
    |> preload(:components)
    |> Repo.one()
  end

  # ── queries (used by MCP and the panel) ────────────────────────────────

  @doc "Applications with the current snapshot and the number of components."
  def list_projects_overview do
    projects = list_projects()
    ids = projects |> Enum.map(& &1.current_snapshot_id) |> Enum.reject(&is_nil/1)

    counts =
      from(c in Component,
        where: c.snapshot_id in ^ids,
        group_by: c.snapshot_id,
        select: {c.snapshot_id, count(c.id)}
      )
      |> Repo.all()
      |> Map.new()

    Enum.map(projects, fn project ->
      %{project: project, components: Map.get(counts, project.current_snapshot_id, 0)}
    end)
  end

  @doc "Finds applications by name (and environment, if given)."
  def find_projects(name, environment \\ nil) do
    Project
    |> where(name: ^name)
    |> then(fn q -> if environment, do: where(q, environment: ^environment), else: q end)
    |> preload([:current_snapshot, :source])
    |> Repo.all()
  end

  @doc """
  Components of an application's current snapshot.

  Options: `:scope` (`:all` | `:direct` | `:transitive`), `:query` (part of the name) and `:limit` (max 500).
  """
  def list_components(%Project{current_snapshot_id: nil}, _opts), do: {[], 0}

  def list_components(%Project{current_snapshot_id: snapshot_id}, opts) do
    limit = opts |> Keyword.get(:limit, 100) |> min(500) |> max(1)

    base =
      Component
      |> where(snapshot_id: ^snapshot_id)
      |> scope_filter(Keyword.get(opts, :scope, :all))
      |> name_filter(Keyword.get(opts, :query))

    total = Repo.aggregate(base, :count)
    {base |> order_by([c], [c.ecosystem, c.name]) |> limit(^limit) |> Repo.all(), total}
  end

  defp scope_filter(q, :direct), do: where(q, [c], c.direct == true)
  defp scope_filter(q, :transitive), do: where(q, [c], c.direct == false)
  defp scope_filter(q, _), do: q

  defp name_filter(q, nil), do: q
  defp name_filter(q, ""), do: q

  defp name_filter(q, text) do
    escaped = text |> String.downcase() |> String.replace(~r/([\\%_])/, "\\\\\\1")
    where(q, [c], fragment("lower(?) LIKE ? ESCAPE '\\'", c.name, ^"%#{escaped}%"))
  end

  @doc "Which applications (current snapshot) have a package, and at which version."
  def find_package(name, version \\ nil) do
    # No JOIN on purpose: ecto_sqlite3 0.26 cannot build JOINs with Ecto 3.15.
    projects = Project |> where([p], not is_nil(p.current_snapshot_id)) |> Repo.all()
    by_snapshot = Map.new(projects, &{&1.current_snapshot_id, &1})

    Component
    |> where([c], c.snapshot_id in ^Map.keys(by_snapshot) and c.name == ^name)
    |> then(fn q -> if version, do: where(q, [c], c.version == ^version), else: q end)
    |> Repo.all()
    |> Enum.map(&{Map.fetch!(by_snapshot, &1.snapshot_id), &1})
    |> Enum.sort_by(fn {p, c} -> {p.name, c.version} end)
  end

  @doc "Path that brought a package into the project (`via` + the package itself), or `nil` if absent."
  def dependency_path(%Project{current_snapshot_id: nil}, _name), do: nil

  def dependency_path(%Project{current_snapshot_id: snapshot_id}, name) do
    case Repo.all(from c in Component, where: c.snapshot_id == ^snapshot_id and c.name == ^name) do
      [] ->
        nil

      components ->
        Enum.map(components, fn c ->
          %{
            package: c.name,
            version: c.version,
            ecosystem: c.ecosystem,
            direct: c.direct,
            path: c.via ++ [c.name]
          }
        end)
    end
  end
end
