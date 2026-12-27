defmodule AppWeb.FindingsLive do
  @moduledoc """
  Todos os achados, de todas as aplicações: abertos, resolvidos (a prova de que o ciclo funciona) e
  descartados (com o motivo). Descartado pode ser reaberto por uma pessoa.
  """
  use AppWeb, :live_view

  alias App.{Findings, Inventory}

  @statuses [{"open", "Abertos"}, {"resolved", "Resolvidos"}, {"dismissed", "Descartados"}]

  @impl true
  def mount(_params, _session, socket) do
    projects = Inventory.list_projects()

    {:ok,
     socket
     |> assign(:page_title, "Achados")
     |> assign(:statuses, @statuses)
     |> assign(:project_options, [
       {"Todas as aplicações", ""} | Enum.map(projects, &project_option/1)
     ])
     |> assign(:filter_form, to_form(%{"app" => ""}, as: :filter))}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    status =
      if params["status"] in Enum.map(@statuses, &elem(&1, 0)), do: params["status"], else: "open"

    project_id = blank_to_nil(params["app"])
    findings = Findings.list_all(status: status, project_id: project_id)

    {:noreply,
     socket
     |> assign(:status, status)
     |> assign(:project_id, project_id)
     |> assign(:counts, Findings.counts_all(project_id))
     |> assign(:total, length(findings))
     |> assign(:filter_form, to_form(%{"app" => project_id || ""}, as: :filter))
     |> stream(:findings, findings, reset: true)}
  end

  @impl true
  def handle_event("filter", %{"filter" => %{"app" => app}}, socket) do
    {:noreply, push_patch(socket, to: findings_path(socket.assigns.status, blank_to_nil(app)))}
  end

  def handle_event("reopen", %{"id" => id}, socket) do
    case Findings.reopen(Findings.get!(id)) do
      {:ok, _} ->
        {:noreply,
         push_patch(socket, to: findings_path(socket.assigns.status, socket.assigns.project_id))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Só achados descartados podem ser reabertos.")}
    end
  end

  defp findings_path(status, project_id) do
    query = Enum.reject([status: status, app: project_id], fn {_k, v} -> is_nil(v) end)
    ~p"/findings?#{query}"
  end

  defp project_option(project), do: {"#{project.name} (#{project.environment})", project.id}

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp sev_label("critical"), do: "Crítica"
  defp sev_label("high"), do: "Alta"
  defp sev_label("medium"), do: "Média"
  defp sev_label("low"), do: "Baixa"
  defp sev_label(_), do: "Info"

  defp sev_chip("critical"), do: "bg-v-crit text-white"
  defp sev_chip("high"), do: "bg-v-high text-white"
  defp sev_chip("medium"), do: "bg-v-med text-v-ink"
  defp sev_chip(_), do: "bg-v-sunk text-v-ink"

  defp reach_label("reachable"), do: "Alcançável"
  defp reach_label("unreachable"), do: "Sem caminho de chamada"
  defp reach_label(_), do: "Sem análise"

  defp resolution_text("auto_version_changed"), do: "A aplicação subiu com a versão corrigida."
  defp resolution_text("auto_package_removed"), do: "O pacote saiu do inventário."
  defp resolution_text("dismissed_by_agent"), do: "Descartado."
  defp resolution_text(_), do: nil

  defp ago(nil), do: "—"
  defp ago(at), do: Calendar.strftime(at, "%d/%m/%Y %H:%M")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.site_header active={:findings} />

      <main class="mx-auto max-w-[1240px] px-6 pb-24">
        <h1 class="max-w-[22ch] text-balance text-[2.2rem] font-semibold leading-[1.05] sm:text-[2.8rem]">
          Achados
        </h1>
        <p class="mt-3 max-w-[62ch] text-v-muted">
          Avisos oficiais (osv.dev), o que as IAs encontraram e o que foi copiado para outras aplicações com o mesmo pacote.
          Um achado só vira <strong class="font-semibold text-v-ink">resolvido</strong>
          quando a aplicação sobe de novo com a versão corrigida.
        </p>

        <section class="v-card mt-8 p-6">
          <div class="flex flex-wrap items-center justify-between gap-4">
            <nav id="findings-tabs" aria-label="Status" class="flex items-center gap-1 text-[15px]">
              <.link
                :for={{value, label} <- @statuses}
                id={"tab-#{value}"}
                patch={findings_path(value, @project_id)}
                aria-current={if(@status == value, do: "page")}
                class={[
                  "rounded-full px-3.5 py-1.5 transition-colors duration-200",
                  if(@status == value,
                    do: "bg-v-ink text-v-paper",
                    else: "text-v-muted hover:bg-v-sunk hover:text-v-ink"
                  )
                ]}
              >
                {label} <span class="font-mono text-xs opacity-70">{Map.get(@counts, value)}</span>
              </.link>
            </nav>

            <.link
              href={~p"/findings/report?#{[status: @status, app: @project_id || ""]}"}
              target="_blank"
              id="export-pdf"
              class="ml-auto rounded-full border border-v-hair px-4 py-1.5 text-sm hover:border-v-ink"
            >
              {gettext("Export PDF")}
            </.link>

            <.form for={@filter_form} id="filter-form" phx-change="filter" class="w-full sm:w-72">
              <.input
                field={@filter_form[:app]}
                type="select"
                options={@project_options}
                class="w-full rounded-xl border border-v-hair bg-v-paper px-3.5 py-2.5 text-[15px] focus:border-v-ink focus:outline-none v-select"
              />
            </.form>
          </div>

          <ul id="findings" phx-update="stream" class="mt-4 divide-y divide-v-hair">
            <li id="findings-empty" class="hidden py-10 text-center text-v-muted only:block">
              Nenhum achado {String.downcase(elem(Enum.find(@statuses, &(elem(&1, 0) == @status)), 1))} aqui.
            </li>
            <li :for={{dom_id, f} <- @streams.findings} id={dom_id} class="py-5">
              <div class="flex flex-wrap items-center gap-x-3 gap-y-1">
                <span class={[
                  "rounded-md px-2 py-0.5 text-xs font-bold uppercase tracking-wide",
                  sev_chip(f.severity)
                ]}>
                  {sev_label(f.severity)}
                </span>
                <span class="font-mono text-[15px] font-semibold">{f.advisory_id ||
                  "sem identificador"}</span>
                <span class="text-sm text-v-muted">{f.package}</span>
                <span class="ml-auto text-sm font-medium">{f.project_label}</span>
              </div>

              <p class="mt-2 max-w-[70ch] text-base leading-snug">{f.title}</p>

              <p class="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1 font-mono text-[13px]">
                <span class="text-v-crit">{f.current_version || f.installed_version}</span>
                <span :if={f.fixed_in} class="flex items-center gap-2">
                  <.icon name="hero-arrow-right-mini" class="size-4 text-v-muted" />
                  <span class="font-semibold text-v-ok">{f.fixed_in}</span>
                  <span class="font-sans text-xs text-v-muted">versão corrigida</span>
                </span>
              </p>

              <p class="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-v-muted">
                <span class="rounded-md bg-v-sunk px-2 py-0.5 font-semibold">{reach_label(
                  f.reachability
                )}</span>
                <span :if={f.origin == "agent"}>Analisado por {f.reported_by}</span>
                <span :if={f.origin == "osv"} id={"#{dom_id}-osv"}>Aviso oficial (osv.dev)</span>
                <span :if={f.origin == "propagated"} id={"#{dom_id}-propagated"}>
                  Propagado de <strong class="text-v-ink">{f.propagated_from}</strong>
                  · {if f.confidence == "exact",
                    do: "mesma versão",
                    else: "versão provavelmente afetada"}
                </span>
                <span>Reportado {ago(f.first_reported_at)}</span>
              </p>

              <div
                :if={f.solution}
                id={"#{dom_id}-solution"}
                class="mt-3 rounded-xl bg-v-sunk px-4 py-3 text-sm"
              >
                <p class="font-semibold">
                  Solução registrada por {f.solution_by}
                  <span class="font-normal text-v-muted">· escrita por IA, confira antes de rodar</span>
                </p>
                <p class="mt-1 max-w-[70ch] whitespace-pre-wrap">{f.solution}</p>
              </div>

              <details :if={f.how_to_fix} id={"#{dom_id}-fix"} class="mt-3 text-sm">
                <summary class="cursor-pointer font-semibold">Como resolver</summary>
                <pre
                  :if={f.how_to_fix.commands != []}
                  class="mt-2 overflow-x-auto rounded-xl bg-v-sunk px-4 py-3 font-mono text-[13px]"
                >{Enum.join(f.how_to_fix.commands, "\n")}</pre>
                <p class="mt-2 max-w-[70ch] text-v-muted">{f.how_to_fix.note}</p>
              </details>

              <div
                :if={f.status != "open"}
                id={"#{dom_id}-resolution"}
                class="mt-3 flex flex-wrap items-center justify-between gap-3 rounded-xl bg-v-sunk px-4 py-3 text-sm"
              >
                <p>
                  <span class="font-semibold">{resolution_text(f.resolution)}</span>
                  <span :if={f.resolution_note} class="text-v-muted">{f.resolution_note}</span>
                  <span class="text-v-muted"> · {ago(f.resolved_at)}</span>
                </p>
                <button
                  :if={f.status == "dismissed"}
                  id={"reopen-#{f.id}"}
                  type="button"
                  phx-click="reopen"
                  phx-value-id={f.id}
                  class="rounded-full border border-v-hair bg-v-paper px-4 py-1.5 text-sm transition-colors duration-200 hover:border-v-ink"
                >
                  Reabrir
                </button>
              </div>
            </li>
          </ul>
        </section>
      </main>
    </Layouts.app>
    """
  end
end
