defmodule App.Inventory do
  @moduledoc """
  Contexto do inventário: aplicações monitoradas, o que cada uma estava rodando
  quando subiu (snapshots) e os componentes de cada snapshot.
  """
  import Ecto.Query

  alias App.Inventory.{Component, Fingerprint, Payload, Project, Snapshot, Source}
  alias App.Repo

  @token_prefix "avt_"

  # ── aplicações (token) ──────────────────────────────────────────────────

  @doc """
  Cadastra uma aplicação (nome + stack) e devolve `{:ok, source, token}`. O token em texto puro
  aparece só aqui; no banco fica apenas o hash. Os ambientes nascem sozinhos quando a lib reporta.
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

  @doc "Aplicações cujo repositório é o `url` (em qualquer forma de escrita), com os ambientes."
  def find_sources_by_repository(url) do
    case Source.repository_key(url) do
      nil -> []
      key -> Enum.filter(list_sources(), &(Source.repository_key(&1.repository_url) == key))
    end
  end

  @doc "Guarda (ou limpa, com `\"\"`) o link do repositório da aplicação."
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

  @doc "Aplicações cadastradas, com os ambientes que já reportaram."
  def list_sources do
    projects = from(p in Project, order_by: p.environment)
    Source |> order_by(:name) |> preload(projects: ^projects) |> Repo.all()
  end

  @doc """
  Gera um token novo para a aplicação. O antigo deixa de valer na hora (as libs precisam do novo).
  Devolve `{:ok, source, token}`; o texto puro só existe aqui.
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

  @doc "Exclui a aplicação com todos os ambientes, snapshots, componentes e achados dela."
  def delete_source(%Source{} = source), do: Repo.delete(source)

  # ── ambientes ───────────────────────────────────────────────────────────

  @max_environments 10

  @doc """
  O ambiente de uma aplicação: devolve o que já existe ou cria. Um token só pode ter até
  #{@max_environments} ambientes (evita que um valor errado na lib crie ambientes sem fim).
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

  @doc "Liga ou desliga os avisos de um ambiente (alerta de silêncio e de achado novo)."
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
  Registra o inventário enviado por uma lib quando o app sobe.

  Devolve `{:ok, {snapshot, :new | :unchanged}}`. Se o fingerprint já existe, não
  duplica componentes: só atualiza quando subiu e quando foi visto.
  """
  def record_snapshot(%Project{} = project, params) do
    with {:ok, payload} <- Payload.parse(params) do
      do_record(project, payload)
    end
  end

  @doc """
  Entrada da rota de ingestão: o token identifica a aplicação e o `environment` do payload (padrão
  `production`) diz de qual ambiente é o inventário. Ambiente novo é criado na hora.

  Devolve `{:ok, project, {snapshot, :new | :unchanged}}`, `{:error, %{campo => [mensagens]}}` ou
  `{:error, :invalid_environment | :too_many_environments}`.
  """
  def ingest(%Source{} = source, params) do
    with {:ok, payload} <- Payload.parse(params),
         {:ok, project} <- ensure_project(source, payload.environment),
         {:ok, result} <- do_record(project, payload) do
      {:ok, project, result}
    end
  end

  @doc """
  Apaga os snapshots antigos de um ambiente, mantendo os `keep` mais recentes e sempre o atual. Os
  componentes saem junto (cascata). Sem isso o histórico só cresce.
  """
  def prune_snapshots(%Project{} = project, keep \\ nil) do
    keep = keep || Application.get_env(:app, :snapshots_keep) || 20

    # O atual sempre fica; os demais vagas (keep - 1) vão para os mais recentes.
    current = project.current_snapshot_id || Ecto.UUID.generate()

    stale =
      Snapshot
      |> where([s], s.project_id == ^project.id and s.id != ^current)
      |> order_by([s], desc: s.inserted_at, desc: s.id)
      |> select([s], s.id)
      |> Repo.all()
      |> Enum.drop(max(keep - 1, 0))

    case stale do
      [] -> 0
      ids -> ids |> then(&Repo.delete_all(from s in Snapshot, where: s.id in ^&1)) |> elem(0)
    end
  end

  defp do_record(project, payload) do
    fingerprint = Fingerprint.compute(payload)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.transaction(fn ->
      {snapshot, status} =
        case Repo.get_by(Snapshot, project_id: project.id, fingerprint: fingerprint) do
          nil -> {insert_snapshot(project, payload, fingerprint, now), :new}
          existing -> {touch_snapshot(existing, payload, now), :unchanged}
        end

      project
      |> Ecto.Changeset.change(
        current_snapshot_id: snapshot.id,
        last_seen_at: now,
        stale_notified_at: nil
      )
      |> Repo.update!()

      {snapshot, status}
    end)
    |> tap(fn
      {:ok, {snapshot, :new}} -> prune_snapshots(%{project | current_snapshot_id: snapshot.id})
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
  Sinal de vida. Devolve `:ok` se o fingerprint bate com o snapshot atual, ou
  `:resend` se o servidor não conhece esse inventário e a lib deve reenviá-lo.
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

    if is_binary(fingerprint) and fingerprint == current, do: :ok, else: :resend
  end

  @doc """
  Heartbeat pelo token da aplicação: o `environment` diz qual ambiente está vivo. Ambiente que o
  servidor não conhece pede o reenvio do inventário (que o cria).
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

  # ── consultas (usadas pelo MCP e pelo painel) ──────────────────────────

  @doc "Aplicações com o snapshot atual e o total de componentes."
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

  @doc "Busca aplicações pelo nome (e ambiente, se informado)."
  def find_projects(name, environment \\ nil) do
    Project
    |> where(name: ^name)
    |> then(fn q -> if environment, do: where(q, environment: ^environment), else: q end)
    |> preload([:current_snapshot, :source])
    |> Repo.all()
  end

  @doc """
  Componentes do snapshot atual de uma aplicação.

  Opções: `:scope` (`:all` | `:direct` | `:transitive`), `:query` (parte do nome) e `:limit` (máx. 500).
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

  @doc "Em quais aplicações (snapshot atual) um pacote está, e em que versão."
  def find_package(name, version \\ nil) do
    # Sem JOIN de propósito: o ecto_sqlite3 0.26 não monta JOIN com o Ecto 3.15.
    projects = Project |> where([p], not is_nil(p.current_snapshot_id)) |> Repo.all()
    by_snapshot = Map.new(projects, &{&1.current_snapshot_id, &1})

    Component
    |> where([c], c.snapshot_id in ^Map.keys(by_snapshot) and c.name == ^name)
    |> then(fn q -> if version, do: where(q, [c], c.version == ^version), else: q end)
    |> Repo.all()
    |> Enum.map(&{Map.fetch!(by_snapshot, &1.snapshot_id), &1})
    |> Enum.sort_by(fn {p, c} -> {p.name, c.version} end)
  end

  @doc "Caminho que trouxe um pacote ao projeto (`via` + o próprio pacote), ou `nil` se não existe."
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
