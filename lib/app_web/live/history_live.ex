defmodule AppWeb.HistoryLive do
  @moduledoc "History of an environment: what changed on each report and how it was before."
  use AppWeb, :live_view

  alias App.{Inventory, Settings}
  alias App.Inventory.History

  @impl true
  def mount(_params, _session, socket) do
    options = Enum.map(Inventory.list_projects(), &{"#{&1.name} (#{&1.environment})", &1.id})

    {:ok,
     socket
     |> assign(:page_title, gettext("History"))
     |> assign(:options, options)
     |> assign(:versions, Settings.history_versions())}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    ids = Enum.map(socket.assigns.options, &elem(&1, 1))
    project_id = if params["app"] in ids, do: params["app"], else: List.first(ids)

    {:noreply,
     socket
     |> assign(:project_id, project_id)
     |> assign(:changes, if(project_id, do: History.list(project_id), else: []))
     |> assign(:open, nil)
     |> assign(:packages, [])
     |> assign(:form, to_form(%{"app" => project_id}, as: :filter))}
  end

  @impl true
  def handle_event("filter", %{"filter" => %{"app" => app}}, socket),
    do: {:noreply, push_patch(socket, to: ~p"/history?#{[app: app]}")}

  def handle_event("before", %{"id" => id}, socket) do
    change = Enum.find(socket.assigns.changes, &(&1.id == id))

    if socket.assigns.open == id or is_nil(change) do
      {:noreply, assign(socket, open: nil, packages: [])}
    else
      packages = History.packages(socket.assigns.project_id, change.previous_id)
      {:noreply, assign(socket, open: id, packages: packages)}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    project_id = socket.assigns.project_id

    socket =
      case History.delete(project_id, id) do
        :ok -> put_flash(socket, :info, gettext("Version deleted."))
        {:error, _} -> put_flash(socket, :error, gettext("This version cannot be deleted."))
      end

    {:noreply,
     socket
     |> assign(:changes, History.list(project_id))
     |> assign(:open, nil)
     |> assign(:packages, [])}
  end

  attr :title, :string, required: true
  attr :items, :list, required: true
  attr :class, :string, default: nil

  defp vulnerabilities(assigns) do
    ~H"""
    <div :if={@items != []} class="mt-3">
      <h3 class={["text-xs font-bold uppercase tracking-wide", @class]}>
        {@title} ({length(@items)})
      </h3>
      <ul class="mt-1 space-y-0.5 text-[13px]">
        <li :for={v <- @items}>
          <span class="font-bold uppercase">{v["severity"]}</span>
          <span class="font-mono">{v["package"]} {v["version"]}</span>
          <span class="text-v-muted">{v["advisory_id"]}</span> {v["title"]}
        </li>
      </ul>
    </div>
    """
  end

  defp at(datetime), do: Calendar.strftime(datetime, gettext("%Y-%m-%d %H:%M UTC"))

  attr :title, :string, required: true
  attr :items, :list, required: true
  attr :class, :string, default: nil

  defp group(assigns) do
    ~H"""
    <div :if={@items != []} class="mt-3">
      <h3 class={["text-xs font-bold uppercase tracking-wide", @class]}>
        {@title} ({length(@items)})
      </h3>
      <ul class="mt-1 space-y-0.5 font-mono text-[13px]">
        <li :for={item <- @items}>
          <%= case item do %>
            <% {{ecosystem, name}, old, new} -> %>
              <span class="text-v-muted">{ecosystem}</span> {name}
              <span class="text-v-muted">{old} →</span> {new}
            <% {{ecosystem, name}, version} -> %>
              <span class="text-v-muted">{ecosystem}</span> {name} {version}
          <% end %>
        </li>
      </ul>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.site_header active={:history} />

      <main class="mx-auto max-w-[1240px] px-6 pb-24">
        <h1 class="text-[2.2rem] font-semibold leading-[1.05]">{gettext("History")}</h1>
        <p class="mt-3 max-w-[62ch] text-v-muted">
          {gettext(
            "Each version is what was running after the inventory changed, with its vulnerabilities. The last %{count} are kept; adjust it in Settings.",
            count: @versions
          )}
        </p>

        <section class="v-card mt-8 p-6">
          <.form
            :if={@options != []}
            for={@form}
            id="history-filter"
            phx-change="filter"
            class="w-full sm:w-80"
          >
            <.input
              field={@form[:app]}
              type="select"
              options={@options}
              class="w-full rounded-xl border border-v-hair bg-v-paper px-3.5 py-2.5 text-[15px] v-select"
            />
          </.form>

          <p :if={@changes == []} id="history-empty" class="py-10 text-center text-v-muted">
            {gettext("No versions yet.")}
          </p>

          <ul id="history" class="mt-4 divide-y divide-v-hair">
            <li :for={change <- @changes} id={"change-#{change.id}"} class="py-5">
              <p class="font-semibold">
                {at(change.changed_at)}
                <span :if={change.git_sha} class="ml-2 font-mono text-xs text-v-muted">
                  {String.slice(change.git_sha, 0, 7)}
                </span>
                <span :if={change.current?} class="ml-2 text-xs font-bold uppercase text-v-ok">
                  {gettext("Current")}
                </span>
                <button
                  :if={!change.current?}
                  type="button"
                  id={"delete-#{change.id}"}
                  phx-click="delete"
                  phx-value-id={change.id}
                  data-confirm={gettext("Delete this version? This cannot be undone.")}
                  class="float-right rounded-full border border-v-hair px-3.5 py-1 text-sm font-normal text-v-crit hover:border-v-crit"
                >
                  {gettext("Delete")}
                </button>
              </p>

              <p :if={!change.diff} class="mt-1 text-sm text-v-muted">
                {gettext("No earlier version to compare with.")}
              </p>

              <p :if={is_nil(change.vulnerabilities)} class="mt-2 text-sm text-v-muted">
                {gettext("Vulnerabilities were not recorded for this version.")}
              </p>
              <p :if={change.vulnerabilities == []} class="mt-2 text-sm text-v-ok">
                {gettext("No known vulnerabilities.")}
              </p>
              <.vulnerabilities
                title={gettext("Gone since the previous version")}
                items={change.gone}
                class="text-v-ok"
              />
              <.vulnerabilities
                title={gettext("New in this version")}
                items={change.new}
                class="text-v-crit"
              />
              <details :if={(change.vulnerabilities || []) != []} class="mt-3">
                <summary class="cursor-pointer text-sm font-semibold">
                  {gettext("Vulnerabilities in this version")} ({length(change.vulnerabilities)})
                </summary>
                <.vulnerabilities title={gettext("All")} items={change.vulnerabilities} />
              </details>

              <div :if={change.diff}>
                <.group title={gettext("Updated")} items={change.diff.changed} />
                <.group title={gettext("Added")} items={change.diff.added} class="text-v-ok" />
                <.group title={gettext("Removed")} items={change.diff.removed} class="text-v-crit" />

                <button
                  type="button"
                  id={"before-#{change.id}"}
                  phx-click="before"
                  phx-value-id={change.id}
                  class="mt-3 rounded-full border border-v-hair px-4 py-1.5 text-sm hover:border-v-ink"
                >
                  {gettext("See how it was before")}
                </button>

                <ul
                  :if={@open == change.id}
                  id={"packages-#{change.id}"}
                  class="mt-3 max-h-96 overflow-y-auto rounded-xl bg-v-sunk px-4 py-3 font-mono text-[13px]"
                >
                  <li :for={c <- @packages}>
                    <span class="text-v-muted">{c.ecosystem}</span> {c.name} {c.version}
                  </li>
                </ul>
              </div>
            </li>
          </ul>
        </section>
      </main>
    </Layouts.app>
    """
  end
end
