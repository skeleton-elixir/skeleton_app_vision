defmodule AppWeb.FindingsLive do
  @moduledoc """
  Every finding, from every application: open, resolved (proof that the cycle works) and
  dismissed (with the reason). A dismissed one can be reopened by a person.
  """
  use AppWeb, :live_view

  alias App.{Findings, Inventory}

  @statuses ~w(open resolved dismissed)

  @impl true
  def mount(_params, _session, socket) do
    projects = Inventory.list_projects()

    socket = assign(socket, :ai_connected?, App.Agents.connected?())

    {:ok,
     socket
     |> assign(:page_title, gettext("Findings"))
     |> assign(:statuses, Enum.map(@statuses, &{&1, status_label(&1)}))
     |> assign(:project_options, [
       {gettext("All applications"), ""} | Enum.map(projects, &project_option/1)
     ])
     |> assign(:filter_form, to_form(%{"app" => ""}, as: :filter))}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    status = if params["status"] in @statuses, do: params["status"], else: "open"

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
        {:noreply, put_flash(socket, :error, gettext("Only dismissed findings can be reopened."))}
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

  defp status_label("open"), do: gettext("Open")
  defp status_label("resolved"), do: gettext("Resolved")
  defp status_label("dismissed"), do: gettext("Dismissed")

  defp empty_text("open"), do: gettext("No open findings here.")
  defp empty_text("resolved"), do: gettext("No resolved findings here.")
  defp empty_text("dismissed"), do: gettext("No dismissed findings here.")

  defp sev_label("critical"), do: gettext("Critical")
  defp sev_label("high"), do: gettext("High")
  defp sev_label("medium"), do: gettext("Medium")
  defp sev_label("low"), do: gettext("Low")
  defp sev_label(_), do: gettext("Info")

  defp sev_chip("critical"), do: "bg-v-crit text-white"
  defp sev_chip("high"), do: "bg-v-high text-white"
  defp sev_chip("medium"), do: "bg-v-med text-v-ink"
  defp sev_chip(_), do: "bg-v-sunk text-v-ink"

  defp reach_atom("reachable"), do: :reachable
  defp reach_atom("unreachable"), do: :unreachable
  defp reach_atom(_), do: :unknown

  defp resolution_text("auto_version_changed"),
    do: gettext("The application was deployed with the fixed version.")

  defp resolution_text("auto_package_removed"), do: gettext("The package left the inventory.")
  defp resolution_text("dismissed_by_agent"), do: gettext("Dismissed.")
  defp resolution_text(_), do: nil

  defp ago(nil), do: "—"
  defp ago(at), do: Calendar.strftime(at, gettext("%Y-%m-%d %H:%M"))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.site_header active={:findings} />

      <main class="mx-auto max-w-[1240px] px-6 pb-24">
        <h1 class="max-w-[22ch] text-balance text-[2.2rem] font-semibold leading-[1.05] sm:text-[2.8rem]">
          {gettext("Findings")}
        </h1>
        <p class="mt-3 max-w-[62ch] text-v-muted">
          {gettext(
            "Official advisories (osv.dev), what the AIs found and what was copied to other applications with the same package. A finding only becomes"
          )} <strong class="font-semibold text-v-ink">{gettext("resolved")}</strong>
          {gettext("when the application is deployed again with the fixed version.")}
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
              {empty_text(@status)}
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
                  gettext("no identifier")}</span>
                <span class="text-sm text-v-muted">{f.package}</span>
                <span class="ml-auto text-sm font-medium">{f.project_label}</span>
              </div>

              <p class="mt-2 max-w-[70ch] text-base leading-snug">{f.title}</p>

              <p class="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1 font-mono text-[13px]">
                <span class="text-v-crit">{f.current_version || f.installed_version}</span>
                <span :if={f.fixed_in} class="flex items-center gap-2">
                  <.icon name="hero-arrow-right-mini" class="size-4 text-v-muted" />
                  <span class="font-semibold text-v-ok">{f.fixed_in}</span>
                  <span class="font-sans text-xs text-v-muted">{gettext("fixed version")}</span>
                </span>
              </p>

              <p class="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-v-muted">
                <span :if={f.origin == "agent"}>{gettext("Analyzed by %{agent}", agent: f.reported_by)}</span>
                <span :if={f.origin == "osv"} id={"#{dom_id}-osv"}>{gettext(
                  "Official advisory (osv.dev)"
                )}</span>
                <span :if={f.origin == "propagated"} id={"#{dom_id}-propagated"}>
                  {gettext("Propagated from")} <strong class="text-v-ink">{f.propagated_from}</strong>
                  · {if f.confidence == "exact",
                    do: gettext("same version"),
                    else: gettext("version probably affected")}
                </span>
                <span>{gettext("Reported %{at}", at: ago(f.first_reported_at))}</span>
              </p>

              <.impact
                :if={App.Findings.Finding.analyzed?(f)}
                id={"#{dom_id}-impact"}
                reach={reach_atom(f.reachability)}
                class="mt-3"
              />

              <.ask_ai
                :if={f.status == "open" and !App.Findings.Finding.analyzed?(f)}
                id={"#{dom_id}-ask"}
                connected={@ai_connected?}
                advisory={f.advisory_id || f.package}
                app={f.project_label}
                class="mt-3"
              />

              <div
                :if={f.solution}
                id={"#{dom_id}-solution"}
                class="mt-3 rounded-xl bg-v-sunk px-4 py-3 text-sm"
              >
                <p class="font-semibold">
                  {gettext("Solution recorded by %{agent}", agent: f.solution_by)}
                  <span class="font-normal text-v-muted">· {gettext(
                    "written by AI, check it before running"
                  )}</span>
                </p>
                <p class="mt-1 max-w-[70ch] whitespace-pre-wrap">{f.solution}</p>
              </div>

              <details :if={f.how_to_fix} id={"#{dom_id}-fix"} class="mt-3 text-sm">
                <summary class="cursor-pointer font-semibold">{gettext("How to fix")}</summary>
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
                  {gettext("Reopen")}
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
