defmodule App.Findings do
  @moduledoc """
  Achados que agentes externos geram sobre as aplicações, e o ciclo de vida deles.

  O agente não fica neste projeto: ele envia achados pelo MCP e, na vez seguinte, recebe de
  volta o que mandou antes com o status atual. Quem decide que algo foi **resolvido** é o
  inventário: quando uma aplicação sobe com outras versões, `reconcile/1` confere cada achado
  aberto contra o snapshot atual.
  """
  import Ecto.Query

  alias App.Findings.Finding
  alias App.Remediation
  alias App.Inventory.{Component, Project}
  alias App.Repo

  @max_per_submit 100
  @severity_rank %{"critical" => 0, "high" => 1, "medium" => 2, "low" => 3, "info" => 4}

  # ── envio ───────────────────────────────────────────────────────────────

  @doc """
  Registra os achados de um agente. Devolve `{:ok, resumo}` com o resultado de cada achado
  (`created`, `updated`, `reopened`, `ignored_dismissed`) e `resolved_since_last_report`: o que
  foi resolvido desde a última vez que ESTE agente reportou nesta aplicação.
  """
  def submit(%Project{} = project, agent_name, items) when is_list(items) do
    cond do
      items == [] ->
        {:error, "Envie ao menos um achado."}

      length(items) > @max_per_submit ->
        {:error, "No máximo #{@max_per_submit} achados por envio."}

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

    # Reconcilia de novo: se o agente reportou algo que o inventário já desmente, ele fica sabendo.
    reconcile(project)

    # O mesmo pacote vulnerável em outras aplicações também é sinalizado.
    propagate_from(project)

    loaded = Enum.map(results, fn %{id: id} = r -> {r, Repo.get!(Finding, id)} end)

    # Aviso ativo: só o que nasceu agora e continua aberto depois da conferência com o inventário.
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

        # Campos que o agente não mandou não apagam o que já existe.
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

  # Mesma vulnerabilidade reportada com outro identificador (CVE x GHSA) é o mesmo achado.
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

  # Soma os identificadores e mantém o CVE como principal.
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
      # prefere o CVE como id principal; os demais viram aliases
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

  # Todos os identificadores da mesma vulnerabilidade (CVE, GHSA, OSV...), normalizados.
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

  # ── avisos oficiais (OSV) ──────────────────────────────────────────────

  @doc """
  Sincroniza os achados de origem `osv` de uma aplicação com o resultado atual do cruzamento.

  Cria os que faltam e reabre os resolvidos que voltaram. Não toca no que um agente escreveu nem no que
  foi descartado. Achados `osv` que sumiram do resultado são resolvidos.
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
        "A versão instalada não está mais no aviso."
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
        # Só os fatos do aviso: o que um agente complementou (análise, recomendação) fica.
        changes = Map.merge(Map.take(attrs, [:installed_version, :fixed_in, :aliases]), seen)
        {existing |> Ecto.Changeset.change(changes) |> Repo.update!(), false}

      existing ->
        {existing, false}
    end
  end

  # ── como resolver (escrito por um agente) ──────────────────────────────

  @doc "Grava a solução no achado e nos iguais (mesma vulnerabilidade e pacote) das outras aplicações."
  def save_solution(%Finding{} = finding, agent_name, solution) do
    set = [
      solution: solution,
      solution_by: agent_name,
      solution_at: DateTime.truncate(now(), :second)
    ]

    {total, _} = Finding |> where(key: ^finding.key) |> Repo.update_all(set: set)
    {:ok, get!(finding.id), total}
  end

  # Quem aparece depois já nasce com a solução conhecida.
  defp known_solution(key) do
    Finding
    |> where([f], f.key == ^key and not is_nil(f.solution))
    |> order_by(desc: :solution_at)
    |> limit(1)
    |> select([f], map(f, [:solution, :solution_by, :solution_at]))
    |> Repo.one() || %{}
  end

  # ── propagação entre aplicações ────────────────────────────────────────

  @doc """
  Sinaliza, em todas as outras aplicações (e ambientes) que usam o mesmo pacote, o que um agente já
  confirmou numa delas. A busca parte dos achados `open` gravados por agentes (`origin: "agent"`):

  - **mesma versão** reportada → achado propagado com confiança `exact`;
  - **versão abaixo da corrigida** (e, se o agente informou `affected_from`, a partir dela) → `probable`.

  Quem chega depois também entra: `propagate_to/1` roda a cada inventário novo. Nunca mexe em achado já
  existente na aplicação destino (aberto, resolvido ou descartado). A alcançabilidade não se propaga:
  o achado nasce sem análise para o agente confirmar app a app.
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

  @doc "Confere um inventário novo contra os achados abertos dos agentes nas outras aplicações."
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

  # Um aviso por aplicação a cada envio: no máximo 5 linhas, e só o que é crítico ou alto.
  defp notify_new(project, findings) do
    important = Enum.filter(findings, &(&1.severity in ~w(critical high)))

    if important != [] and project.notify and App.Settings.notify_findings?() do
      label = "#{project.name} (#{project.environment})"
      shown = important |> Enum.sort_by(&Map.get(@severity_rank, &1.severity, 9)) |> Enum.take(5)
      more = length(important) - length(shown)

      lines =
        Enum.map(shown, fn f ->
          fix = if f.fixed_in, do: ", corrigido na #{f.fixed_in}", else: ""

          from =
            if f.origin == "propagated",
              do:
                " [propagado de #{f.propagated_from}, #{if f.confidence == "exact", do: "mesma versão", else: "provável"}]",
              else: ""

          "• #{String.upcase(f.severity)}: #{f.package} #{f.installed_version}#{fix}. #{f.advisory_id || "sem CVE"} — #{f.title}#{from}"
        end)

      extra = if more > 0, do: ["… e mais #{more}"], else: []
      header = "🔴 #{length(important)} achado(s) novo(s) em #{label}"

      App.Notifier.notify(
        Enum.join([header | lines] ++ extra ++ ["#{AppWeb.Endpoint.url()}/findings"], "\n")
      )
    end

    :ok
  end

  # {confiança, versão encontrada}; `{nil, nil}` quando a aplicação não é afetada.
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

  # Só afirma "abaixo" quando as duas versões são comparáveis.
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

  # ── reconciliação com o inventário ─────────────────────────────────────

  @doc """
  Confere os achados abertos contra o snapshot atual da aplicação:

  - pacote sumiu → resolvido (`auto_package_removed`);
  - a versão reportada não está mais lá e a nova já é >= `fixed_in` (ou não há `fixed_in`) → resolvido
    (`auto_version_changed`);
  - mudou de versão mas ainda abaixo de `fixed_in` → continua aberto, com `current_version` atualizada.
  """
  def reconcile(%Project{} = project) do
    project = Repo.get!(Project, project.id)

    components =
      if project.current_snapshot_id do
        Component |> where(snapshot_id: ^project.current_snapshot_id) |> Repo.all()
      else
        []
      end

    # Sem inventário não dá para afirmar nada: nunca resolve às cegas.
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
          "O pacote não está mais no inventário."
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
            "A versão passou de #{finding.installed_version} para #{new_version}."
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

  # Ainda vulnerável só quando sabemos comparar e a versão nova é menor que a corrigida.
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

  # "1.16", "v2.3.1", "1.7.2-rc.1" → Version tolerante (completa com .0).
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

  # ── consultas ──────────────────────────────────────────────────────────

  @doc "Achados de uma aplicação (reconciliados). `status`: `nil` (todos), `\"open\"`, `\"resolved\"` ou `\"dismissed\"`."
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

  # "Como resolver", calculado na leitura a partir do inventário atual de cada aplicação.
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
  Achados de todas as aplicações, para a tela de achados. Opções: `:status` (padrão `"open"`) e
  `:project_id`. Cada achado traz `project_label` ("aplicação (ambiente)"). Reconcilia antes, para o
  status refletir o inventário de agora.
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

  defp project_label(nil), do: "aplicação removida"
  defp project_label(project), do: "#{project.name} (#{project.environment})"

  @doc "Quantidade de achados por status, no total ou de uma aplicação."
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
  Reabre um achado descartado (decisão de uma pessoa). Só vale para descartados: o que foi resolvido pelo
  inventário volta a abrir sozinho se a versão vulnerável voltar.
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

  @doc "Descarta um achado (falso positivo, risco aceito...). O motivo é obrigatório."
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

  @doc "Forma enxuta de um achado, para o agente comparar com o que enviou antes."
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

  # microssegundos: reportar e resolver no mesmo segundo precisa ter ordem definida
  defp now, do: DateTime.utc_now()
end
