defmodule AppWeb.InventoryLive do
  @moduledoc """
  Inventory and risk panel, drawn as a subway map with the real data: each application
  (per environment) has one line per ecosystem, each relevant component a station. The lines
  of one application share its color and are drawn as one group: the first is solid, the others hollow.
  """
  use AppWeb, :live_view

  alias App.Inventory.Overview

  @severity_rank %{critical: 4, high: 3, medium: 2, low: 1, info: 0}

  # map geometry (viewBox units)
  @map_w 1160
  @col_x0 270
  @col_w 92
  @row_y0 40
  @row_h 106
  # band behind a line: from above the badge to below a two-row station label
  @band_top 36
  @band_h 102
  # characters that fit in one row of a station label
  @label_chars 13

  @impl true
  def mount(_params, _session, socket) do
    apps = Overview.apps()

    {:ok,
     socket
     |> assign(:page_title, gettext("Application network"))
     |> assign(:apps, apps)
     |> assign(:agents, Overview.agents())
     |> assign(:ai_connected?, App.Agents.connected?())
     |> assign(:mcp_endpoint, Overview.mcp_endpoint())
     |> assign(:mcp_version, Overview.mcp_version())
     |> assign(:map_w, @map_w)
     |> assign(:map_h, y(max(line_count(apps), 1) - 1) + 70)
     |> assign(:track_end, x(9) + 40)
     |> assign(:animate?, true)}
  end

  @impl true
  def handle_params(_params, _uri, %{assigns: %{apps: []}} = socket) do
    {:noreply, assign(socket, selected: nil, groups: [], links: [])}
  end

  def handle_params(params, _uri, socket) do
    apps = socket.assigns.apps
    selected = Enum.find(apps, &(&1.id == params["app"])) || hd(apps)
    {groups, links} = network(apps)

    {:noreply,
     socket
     |> assign(:selected, selected)
     |> assign(:groups, groups)
     |> assign(:links, links)}
  end

  @impl true
  def handle_event("select", %{"app" => id}, socket) do
    # The entrance animation belongs to the page load only: it does not repeat after the first click.
    {:noreply, socket |> assign(:animate?, false) |> push_patch(to: ~p"/?app=#{id}")}
  end

  def handle_event("select", _params, socket), do: {:noreply, socket}

  # ── network ─────────────────────────────────────────────────────────────

  defp x(col), do: @col_x0 + col * @col_w
  defp y(row), do: @row_y0 + row * @row_h

  defp line_count(apps), do: apps |> Enum.map(&length(&1.lines)) |> Enum.sum()

  defp network(apps) do
    rows =
      apps
      |> Enum.flat_map(fn app -> Enum.map(app.lines, &{app, &1}) end)
      |> Enum.with_index()
      |> Enum.map(fn {{app, line}, i} ->
        dom = if line.main?, do: app.id, else: "#{app.id}-#{line.ecosystem}"
        %{app: app, line: line, dom: dom, i: i, y: y(i), stations: stations(app, line)}
      end)

    links =
      rows
      |> Enum.zip(Enum.drop(rows, 1))
      |> Enum.flat_map(fn {a, b} ->
        for sa <- a.stations,
            sb <- b.stations,
            sa.key != nil,
            sa.col == sb.col,
            sa.key == sb.key do
          %{x: x(sa.col), y1: a.y, y2: b.y, a: a.app.id, b: b.app.id}
        end
      end)

    groups =
      rows
      |> Enum.chunk_by(& &1.app.id)
      |> Enum.map(fn [first | _] = rows ->
        %{
          app: first.app,
          rows: rows,
          y: first.y,
          y_end: List.last(rows).y,
          band_y: first.y - @band_top,
          band_h: (length(rows) - 1) * @row_h + @band_h
        }
      end)

    {groups, links}
  end

  # system, main runtime and the chosen dependencies (with a finding, or direct).
  # The other lines of an application carry only their dependencies.
  defp stations(_app, %{main?: false} = line), do: dep_stations(line.stations, 0)

  defp stations(app, line) do
    vulnerable? = app.os.status == :vulnerable

    os = %{
      col: 0,
      x: x(0),
      key: nil,
      name: app.os.name,
      label: short_os(app.os.name),
      version: app.os.release,
      status: if(vulnerable?, do: :vulnerable, else: :ok),
      severity: if(vulnerable?, do: :critical)
    }

    {runtime, first_dep} =
      case app.runtime do
        [{name, version} | _] ->
          {[
             %{
               col: 1,
               x: x(1),
               key: nil,
               name: name,
               label: label_rows(name),
               version: version,
               status: :ok,
               severity: nil
             }
           ], 2}

        [] ->
          {[], 1}
      end

    [os | runtime] ++ dep_stations(line.stations, first_dep)
  end

  defp dep_stations(deps, first_col) do
    deps
    |> Enum.with_index(first_col)
    |> Enum.map(fn {dep, col} ->
      %{
        col: col,
        x: x(col),
        key: "#{dep.ecosystem}:#{dep.name}",
        name: dep.name,
        label: short(dep.name),
        version: dep.installed,
        status: dep.status,
        severity: dep.severity,
        reach: dep.reach
      }
    end)
  end

  defp sort_cves(cves) do
    rank = fn
      :reachable -> 0
      :unknown -> 1
      :unreachable -> 2
    end

    Enum.sort_by(cves, &{rank.(&1.reach), -Map.fetch!(@severity_rank, &1.severity)})
  end

  defp via_text(%{via: [_ | _] = path}), do: "via " <> Enum.join(path, " → ")
  defp via_text(_), do: nil

  # application name on the line: fits in the space before the first station
  defp clip(name),
    do: if(String.length(name) > 19, do: String.slice(name, 0, 18) <> "…", else: name)

  defp multiple_lines?(app), do: length(app.lines) > 1

  # Text on the left of a line. The application name appears once, on its first line; the environment
  # (when the name carries it) and the language go below, where they are not cut.
  defp line_title(app, %{main?: true}), do: app |> base_name() |> clip()
  defp line_title(_app, line), do: line.label

  defp line_subtitle(app, %{main?: true} = line) do
    [
      if(base_name(app) != app.name, do: app.env),
      if(multiple_lines?(app), do: line.label)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  defp line_subtitle(_app, _line), do: ""

  defp base_name(app), do: String.replace_suffix(app.name, " · #{app.env}", "")

  defp group_status(%{lines: [line]}), do: status_line(line)

  defp group_status(app),
    do: Enum.map_join(app.lines, "; ", &"#{&1.label}: #{status_line(&1)}")

  defp short_os(name) do
    name
    # "Alpine Linux v3.21" -> "Alpine": the version has its own line below.
    |> String.replace(~r/\s+v?\d.*$/, "")
    |> String.replace(~r/\s*(GNU\/Linux|Linux|LTS)\b/i, "")
    |> String.trim()
    |> short()
  end

  # width (in viewBox units) of the tag behind the station label
  defp label_w(st) do
    longest = st.label |> Enum.map(&String.length/1) |> Enum.max()
    # Capped below the column width (@col_w), so neighbours never touch.
    min(max(longest * 7.2, String.length(st.version) * 6.7) + 12, @col_w - 6)
  end

  defp label_h(st), do: 21 + 13 * length(st.label)

  defp short(name) do
    n = String.replace(name, ~r/^@[^\/]+\//, "")
    n = if n != "react-native", do: String.replace_prefix(n, "react-native-", ""), else: n
    label_rows(n)
  end

  # Station name in one or two rows, broken after a separator ("phoenix_live_" / "dashboard").
  # Only what still does not fit is cut; the full name stays in the station's tooltip.
  defp label_rows(name) do
    if String.length(name) <= @label_chars do
      [name]
    else
      {first, rest} =
        ~r/[^-_.\/ ]*[-_.\/ ]?/
        |> Regex.scan(name)
        |> List.flatten()
        |> Enum.reject(&(&1 == ""))
        |> split_row("")

      Enum.map(if(first == "", do: [rest], else: [first, rest]), &cut/1)
    end
  end

  defp split_row([], row), do: {row, ""}

  defp split_row([part | others] = parts, row) do
    if String.length(row <> part) <= @label_chars,
      do: split_row(others, row <> part),
      else: {row, Enum.join(parts)}
  end

  defp cut(row) do
    if String.length(row) > @label_chars,
      do: String.slice(row, 0, @label_chars - 1) <> "…",
      else: row
  end

  # ── derived data ────────────────────────────────────────────────────────

  defp count_sev(cves, sev), do: Enum.count(cves, &(&1.severity == sev))

  defp fleet(apps) do
    cves = Enum.flat_map(apps, & &1.cves)

    %{
      total: length(cves),
      critical: count_sev(cves, :critical),
      high: count_sev(cves, :high),
      medium: count_sev(cves, :medium),
      apps_hit: Enum.count(apps, &(&1.cves != [])),
      apps: length(apps)
    }
  end

  # The dependencies split by line of the application, the line at highest risk first.
  # Within a line they are already sorted by Overview: findings first, then direct dependencies.
  defp itinerary(app) do
    by_ecosystem = Enum.group_by(app.deps, & &1.ecosystem)

    app.lines
    |> Enum.map(&{&1, Map.get(by_ecosystem, &1.ecosystem, [])})
    |> Enum.reject(fn {_line, deps} -> deps == [] end)
    |> Enum.sort_by(fn {_line, [worst | _]} -> -Map.get(@severity_rank, worst.severity, -1) end)
  end

  defp dep_dom(app, %{main?: true}, dep), do: "dep-#{app.id}-#{dom_id(dep.name)}"
  defp dep_dom(app, line, dep), do: "dep-#{app.id}-#{line.ecosystem}-#{dom_id(dep.name)}"

  defp cve_line(app, cve), do: Enum.find(app.lines, hd(app.lines), &(cve in &1.cves))

  defp dom_id(name), do: String.replace(name, ~r/[^a-zA-Z0-9]+/, "-")

  defp status_line(%{cves: []}), do: gettext("Good service")

  defp status_line(%{cves: cves}),
    do:
      Enum.map_join(worst_counts(cves), " · ", fn {sev, n} ->
        "#{n} #{sev_count_label(sev, n)}"
      end)

  # The three most severe levels present: what fits on the left of a line.
  defp worst_counts(cves) do
    [:critical, :high, :medium, :low, :info]
    |> Enum.map(&{&1, count_sev(cves, &1)})
    |> Enum.reject(fn {_sev, n} -> n == 0 end)
    |> Enum.take(3)
  end

  defp sev_count_label(:critical, n), do: ngettext("critical", "critical", n)
  defp sev_count_label(:high, n), do: ngettext("high", "high", n)
  defp sev_count_label(:medium, n), do: ngettext("medium", "medium", n)
  defp sev_count_label(:low, n), do: ngettext("low", "low", n)
  defp sev_count_label(:info, n), do: ngettext("info", "info", n)

  defp freshness(min), do: gettext("%{duration} ago", duration: duration(min))

  defp duration(min) when min < 60, do: gettext("%{count} min", count: min)
  defp duration(min) when min < 1440, do: gettext("%{count} h", count: div(min, 60))
  defp duration(min), do: ngettext("%{count} day", "%{count} days", div(min, 1440))

  # ── styles (literal classes so Tailwind can see them) ──────────────────

  @line_colors ~w(api billing web admin mobile)
  defp line_color(i) when is_integer(i),
    do: "var(--color-v-line-#{Enum.at(@line_colors, rem(i, length(@line_colors)))})"

  defp sev_label(:critical), do: gettext("Critical")
  defp sev_label(:high), do: gettext("High")
  defp sev_label(:medium), do: gettext("Medium")
  defp sev_label(:low), do: gettext("Low")
  defp sev_label(:info), do: gettext("Info")

  defp sev_chip(:critical), do: "bg-v-crit text-white"
  defp sev_chip(:high), do: "bg-v-high text-white"
  defp sev_chip(:medium), do: "bg-v-med text-v-ink"
  defp sev_chip(_), do: "bg-v-sunk text-v-ink"

  defp sev_bg(:critical), do: "bg-v-crit"
  defp sev_bg(:high), do: "bg-v-high"
  defp sev_bg(:medium), do: "bg-v-med"
  defp sev_bg(_), do: "bg-v-hair"

  defp sev_fill(:critical), do: "fill-v-crit"
  defp sev_fill(:high), do: "fill-v-high"
  defp sev_fill(:medium), do: "fill-v-med"
  defp sev_fill(_), do: "fill-v-muted"

  defp agent_dot(:active), do: "bg-v-ok"
  defp agent_dot(:idle), do: "bg-v-hair"

  defp sev_stroke(:critical), do: "stroke-v-crit"
  defp sev_stroke(:high), do: "stroke-v-high"
  defp sev_stroke(:medium), do: "stroke-v-med"
  defp sev_stroke(_), do: "stroke-v-muted"

  defp reach_label(:reachable), do: gettext("Reachable")
  defp reach_label(:unreachable), do: gettext("No call path")
  defp reach_label(:unknown), do: gettext("Not analyzed")

  defp reach_chip(:reachable), do: "bg-v-ink text-v-paper"
  defp reach_chip(_), do: "bg-v-sunk text-v-muted"

  # ── components ──────────────────────────────────────────────────────────

  attr :status, :atom, required: true
  attr :severity, :atom, default: nil
  attr :reach, :atom, default: nil

  defp marker(assigns) do
    ~H"""
    <%= case @status do %>
      <% :ok -> %>
        <circle r="6" class="fill-v-paper stroke-v-ink" stroke-width="3" />
      <% :outdated -> %>
        <circle r="6.5" class="fill-v-paper stroke-v-med" stroke-width="4" />
      <% :vulnerable -> %>
        <rect
          x="-10"
          y="-10"
          width="20"
          height="20"
          rx="5"
          class={
            if(@reach == :unreachable,
              do: ["fill-v-paper", sev_stroke(@severity)],
              else: [sev_fill(@severity), "stroke-v-paper"]
            )
          }
          stroke-width={if(@reach == :unreachable, do: "3", else: "2.5")}
        />
        <path
          class={if(@reach == :unreachable, do: sev_stroke(@severity))}
          d="M-3.7 -3.7 L3.7 3.7 M3.7 -3.7 L-3.7 3.7"
          stroke="white"
          stroke-width="2.6"
          stroke-linecap="round"
          fill="none"
        />
    <% end %>
    """
  end

  attr :line, :map, required: true
  attr :class, :string, default: nil

  # Same badge as on the map: solid on the application's first line, hollow on the others.
  defp line_badge(assigns) do
    ~H"""
    <span class={[
      "grid shrink-0 place-items-center rounded-full font-bold",
      if(@line.main?,
        do: "bg-(--lc) text-white",
        else: "border-(--lc) border-[3px] bg-v-paper text-v-ink"
      ),
      @class
    ]}>
      {@line.mono}
    </span>
    """
  end

  attr :color, :string, required: true
  attr :class, :string, default: nil
  slot :inner_block, required: true

  defp panel_title(assigns) do
    ~H"""
    <h3 class={["flex items-center gap-3 text-lg font-semibold", @class]}>
      <span class="h-[6px] w-7 rounded-full" style={"background: #{@color}"}></span>
      {render_slot(@inner_block)}
    </h3>
    """
  end

  @impl true
  def render(%{apps: []} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.site_header active={:map} />
      <main class="mx-auto max-w-[760px] px-6 pb-24 pt-16">
        <section id="empty-state" class="v-card p-8">
          <h1 class="text-3xl font-semibold">{gettext("No application has reported yet")}</h1>
          <p class="mt-3 text-v-muted">
            {gettext(
              "The map is drawn from what the libs send. Register the first application, copy the token and deploy the application with the lib installed: it shows up here on its own."
            )}
          </p>
          <.link
            id="empty-go-tokens"
            navigate={~p"/tokens"}
            class="mt-6 inline-flex rounded-full bg-v-ink px-5 py-2.5 text-sm font-semibold text-v-paper"
          >
            {gettext("Create the first application")}
          </.link>
        </section>
      </main>
    </Layouts.app>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, :fleet, fleet(assigns.apps))
    assigns = assign(assigns, :lc, line_color(assigns.selected.color))

    ~H"""
    <Layouts.app flash={@flash}>
      <.site_header active={:map}>
        <:aside>
          <div id="mcp-status" class="flex items-center gap-3 text-sm text-v-muted">
            <span class="flex -space-x-2" aria-hidden="true">
              <span
                :for={a <- @agents}
                class="grid size-7 place-items-center rounded-full border-2 border-v-paper bg-v-sunk text-[11px] font-bold text-v-ink"
              >
                {String.first(a.name)}
              </span>
            </span>
            MCP {@mcp_version} · {ngettext(
              "%{count} active agent",
              "%{count} active agents",
              Enum.count(@agents, &(&1.state == :active))
            )}
          </div>
        </:aside>
      </.site_header>

      <main class="mx-auto max-w-[1240px] px-6 pb-24">
        <section
          id="fleet-overview"
          aria-labelledby="fleet-title"
          class="grid gap-6 pt-8 lg:grid-cols-[1fr_auto] lg:items-end"
        >
          <h1
            id="fleet-title"
            class="max-w-[20ch] text-balance text-[2.6rem] font-semibold leading-[1.04] sm:text-[3.1rem]"
          >
            {ngettext(
              "%{count} vulnerability in %{hit} of %{apps} applications",
              "%{count} vulnerabilities in %{hit} of %{apps} applications",
              @fleet.total,
              hit: @fleet.apps_hit,
              apps: @fleet.apps
            )}
          </h1>
          <div class="v-card flex flex-wrap items-center gap-x-8 gap-y-3 px-6 py-4 text-[15px]">
            <p
              :for={{sev, n} <- [critical: @fleet.critical, high: @fleet.high, medium: @fleet.medium]}
              class="flex items-center gap-2.5"
            >
              <span class={["size-3 rounded-[4px]", sev_bg(sev)]}></span>
              <span class="font-semibold">{n}</span>
              <span class="text-v-muted">{sev_count_label(sev, n)}</span>
            </p>
          </div>
        </section>

        <%!-- The map --%>
        <section
          id="network-map-panel"
          aria-label={gettext("Network map")}
          class="v-card mt-6 p-5 sm:p-7"
        >
          <div class="v-scroll overflow-x-auto">
            <svg
              id="network-map"
              viewBox={"0 0 #{@map_w} #{@map_h}"}
              class={["block min-w-[980px] w-full", @animate? && "v-anim"]}
              role="group"
              aria-label={gettext("Application network map")}
            >
              <rect
                :for={l <- @links}
                x={l.x - 8}
                y={l.y1}
                width="16"
                height={l.y2 - l.y1}
                rx="8"
                class="fill-v-paper stroke-v-ink"
                stroke-width="3"
              />

              <g
                :for={group <- @groups}
                id={"app-#{group.app.id}"}
                class="v-row"
                data-active={to_string(group.app.id == @selected.id)}
                role="button"
                tabindex="0"
                aria-label={
                  gettext("Line %{name}: %{status}",
                    name: group.app.name,
                    status: group_status(group.app)
                  )
                }
                aria-pressed={to_string(group.app.id == @selected.id)}
                phx-click="select"
                phx-keyup="select"
                phx-key="Enter"
                phx-value-app={group.app.id}
              >
                <rect
                  :for={class <- ["v-band", "v-hover"]}
                  x="0"
                  y={group.band_y}
                  width={@map_w}
                  height={group.band_h}
                  rx="24"
                  class={class}
                />

                <%!-- ties the badges of an application with several languages --%>
                <path
                  :if={multiple_lines?(group.app)}
                  id={"trunk-#{group.app.id}"}
                  d={"M 24 #{group.y} V #{group.y_end}"}
                  stroke={line_color(group.app.color)}
                  stroke-width="8"
                />

                <g :for={row <- group.rows} id={"line-#{row.dom}"}>
                  <path
                    d={"M 228 #{row.y} H #{@track_end}"}
                    id={"track-#{row.dom}"}
                    pathLength="1"
                    class="v-track"
                    style={"--r: #{row.i}"}
                    stroke={line_color(row.app.color)}
                    stroke-width={if(row.app.id == @selected.id, do: "14", else: "8")}
                    stroke-linecap="round"
                    fill="none"
                  />
                  <path
                    :if={!row.line.main?}
                    d={"M 228 #{row.y} H #{@track_end}"}
                    pathLength="1"
                    class="v-track stroke-v-paper"
                    style={"--r: #{row.i}"}
                    stroke-width={if(row.app.id == @selected.id, do: "6", else: "3")}
                    stroke-linecap="round"
                    fill="none"
                  />

                  <circle
                    cx="24"
                    cy={row.y}
                    r={if(row.line.main?, do: "19", else: "17")}
                    fill={
                      if(row.line.main?, do: line_color(row.app.color), else: "var(--color-v-paper)")
                    }
                    stroke={line_color(row.app.color)}
                    stroke-width={if(row.line.main?, do: "0", else: "4")}
                  />
                  <text
                    x="24"
                    y={row.y}
                    dy="0.35em"
                    text-anchor="middle"
                    class={if(row.line.main?, do: "fill-white", else: "fill-v-ink")}
                    font-size="13"
                    font-weight="700"
                  >
                    {row.line.mono}
                  </text>

                  <% subtitle = line_subtitle(row.app, row.line) %>
                  <text
                    x="54"
                    y={row.y - if(subtitle == "", do: 4, else: 13)}
                    class="fill-v-ink"
                    font-size="17"
                    font-weight="600"
                  >
                    {line_title(row.app, row.line)}
                  </text>
                  <text
                    :if={subtitle != ""}
                    x="54"
                    y={row.y + 5}
                    class="fill-v-muted"
                    font-size="13"
                    font-weight="500"
                  >
                    {subtitle}
                  </text>
                  <text
                    x="54"
                    y={row.y + if(subtitle == "", do: 15, else: 23)}
                    class={if(row.line.cves == [], do: "fill-v-ok", else: "fill-v-ink")}
                    font-size="13"
                    font-weight="600"
                  >
                    <%= if row.line.cves == [] do %>
                      {status_line(row.line)}
                    <% else %>
                      <tspan :for={{{sev, n}, i} <- Enum.with_index(worst_counts(row.line.cves))}>
                        <tspan class={sev_fill(sev)} dx={if(i > 0, do: "5", else: "0")}>■</tspan>
                        {n} {sev_count_label(sev, n)}
                      </tspan>
                    <% end %>
                  </text>

                  <g
                    :for={st <- row.stations}
                    id={"st-#{row.dom}-#{st.col}"}
                    class="v-station"
                    style={"--r: #{row.i}; --c: #{st.col}"}
                  >
                    <title>{st.name} {st.version}</title>
                    <g transform={"translate(#{st.x} #{row.y})"}>
                      <.marker status={st.status} severity={st.severity} reach={st[:reach]} />
                    </g>
                    <g class="v-lbl">
                      <rect
                        x={st.x - label_w(st) / 2}
                        y={row.y + 15}
                        width={label_w(st)}
                        height={label_h(st)}
                        rx="7"
                        class="fill-v-paper"
                      />
                      <text
                        :for={{text, i} <- Enum.with_index(st.label)}
                        x={st.x}
                        text-anchor="middle"
                        y={row.y + 28 + i * 13}
                        class="fill-v-ink"
                        font-size="12"
                        font-weight="600"
                      >
                        {text}
                      </text>
                      <text
                        x={st.x}
                        text-anchor="middle"
                        y={row.y + 29 + length(st.label) * 13}
                        class="fill-v-muted"
                        font-size="11"
                        font-family="var(--font-v-mono)"
                      >
                        {st.version}
                      </text>
                    </g>
                  </g>
                </g>
              </g>
            </svg>
          </div>

          <ul
            id="map-legend"
            class="mt-6 flex flex-wrap gap-x-8 gap-y-2 border-t border-v-hair pt-5 text-sm text-v-muted"
          >
            <li class="flex items-center gap-2">
              <svg viewBox="-10 -10 20 20" class="size-4" aria-hidden="true"><circle
                r="6"
                class="fill-v-paper stroke-v-ink"
                stroke-width="3"
              /></svg> {gettext("up to date")}
            </li>
            <li class="flex items-center gap-2">
              <svg viewBox="-12 -12 24 24" class="size-5" aria-hidden="true"><.marker
                status={:vulnerable}
                severity={:high}
              /></svg> {gettext("CVE in the call path")}
            </li>
            <li class="flex items-center gap-2">
              <svg viewBox="-12 -12 24 24" class="size-5" aria-hidden="true">
                <.marker status={:vulnerable} severity={:high} reach={:unreachable} />
              </svg>
              {gettext("CVE without a call path")}
            </li>
            <li class="flex items-center gap-2">
              <svg viewBox="0 0 16 28" class="h-5 w-3" aria-hidden="true"><rect
                x="2"
                y="1"
                width="12"
                height="26"
                rx="6"
                class="fill-v-paper stroke-v-ink"
                stroke-width="2.5"
              /></svg> {gettext("interchange: package used on two lines")}
            </li>
            <li
              :if={Enum.any?(@apps, &multiple_lines?/1)}
              id="legend-languages"
              class="flex items-center gap-2"
            >
              <svg viewBox="0 0 14 28" class="h-6 w-3" aria-hidden="true">
                <path d="M7 6 V22" class="stroke-v-ink" stroke-width="3" />
                <circle cx="7" cy="6" r="6" class="fill-v-ink" />
                <circle cx="7" cy="21" r="4.75" class="fill-v-paper stroke-v-ink" stroke-width="2.5" />
              </svg>
              {gettext("linked lines: same application, one per language")}
            </li>
            <li class="hidden basis-full sm:block">{gettext("Hover a line to see its stations")}</li>
          </ul>
        </section>

        <%!-- Selected line --%>
        <div
          id="app-detail"
          class="mt-6 grid gap-6 lg:grid-cols-2 lg:items-start"
          style={"--lc: #{@lc}"}
        >
          <section aria-labelledby="detail-title" class="min-w-0 space-y-6">
            <div class="v-card p-6">
              <div class="flex items-center gap-4">
                <div class="flex shrink-0 -space-x-2" aria-hidden="true">
                  <.line_badge
                    :for={line <- @selected.lines}
                    line={line}
                    class="size-11 text-base ring-3 ring-v-paper sm:size-14 sm:text-lg"
                  />
                </div>
                <div class="min-w-0">
                  <h2 id="detail-title" class="text-2xl font-semibold sm:text-3xl">
                    {@selected.name}
                  </h2>
                  <p class="text-sm text-v-muted">
                    {Enum.map_join(@selected.lines, " + ", & &1.label)} · {@selected.env} · {gettext(
                      "last report"
                    )} {freshness(@selected.reported_min)}
                    <span :if={@selected.git_sha} id="git-sha">
                      ·
                      <a
                        :if={@selected.commit_href}
                        href={@selected.commit_href}
                        target="_blank"
                        rel="noopener noreferrer"
                        class="font-mono underline decoration-v-hair underline-offset-2 hover:text-v-ink"
                      >
                        {String.slice(@selected.git_sha, 0, 7)}
                      </a>
                      <span :if={!@selected.commit_href} class="font-mono">
                        {String.slice(@selected.git_sha, 0, 7)}
                      </span>
                    </span>
                  </p>
                </div>
              </div>

              <div
                :if={@selected.reported_min > 1440}
                id="stale-warning"
                class="mt-6 flex items-start gap-3 rounded-2xl bg-v-crit/10 p-4 text-sm"
              >
                <.icon name="hero-clock" class="mt-0.5 size-5 shrink-0 text-v-crit" />
                <p>
                  <strong class="font-semibold">{gettext("Data may be out of date.")}</strong>
                  {gettext(
                    "This line has not reported for %{duration}; the inventory may not reflect production.",
                    duration: duration(@selected.reported_min)
                  )}
                </p>
              </div>

              <div id="system-panel" class="mt-8 border-t border-v-hair pt-8">
                <.panel_title color={@lc}>{gettext("System and runtime")}</.panel_title>
                <dl class="mt-5 grid grid-cols-2 gap-x-8 gap-y-5">
                  <div class="col-span-2">
                    <dt class="text-xs uppercase tracking-wider text-v-muted">
                      {gettext("Operating system")}
                    </dt>
                    <dd class="mt-1 flex flex-wrap items-center gap-2 text-lg font-semibold">
                      {@selected.os.name}
                      <span
                        :if={@selected.os.status == :vulnerable}
                        class="rounded-md bg-v-crit px-1.5 py-0.5 text-[11px] font-bold uppercase text-white"
                      >
                        {gettext("CVE in the base image")}
                      </span>
                    </dd>
                    <dd class="font-mono text-xs text-v-muted">
                      {@selected.os.release} · kernel {@selected.os.kernel}
                    </dd>
                  </div>
                  <div :for={{label, value} <- @selected.runtime}>
                    <dt class="text-xs uppercase tracking-wider text-v-muted">{label}</dt>
                    <dd class="mt-1 font-mono text-lg font-semibold">{value}</dd>
                  </div>
                </dl>
              </div>
            </div>

            <div class="v-card p-6">
              <.panel_title color={@lc}>{gettext("Itinerary, risk first")}</.panel_title>
              <div id="itinerary">
                <div :for={{line, deps} <- itinerary(@selected)} class="mt-5">
                  <h4
                    :if={multiple_lines?(@selected)}
                    id={"itinerary-#{line.ecosystem}"}
                    class="flex items-center gap-3 text-[15px] font-semibold"
                  >
                    <.line_badge line={line} class="-ml-[3px] size-8 text-xs" />
                    {line.label}
                    <span
                      :if={@selected.deps_total == length(@selected.deps)}
                      class="font-mono text-[13px] font-normal text-v-muted"
                    >
                      {length(deps)}
                    </span>
                  </h4>
                  <ol class="ml-[10px] mt-3 border-l-[6px] border-(--lc)">
                    <li
                      :for={dep <- deps}
                      id={dep_dom(@selected, line, dep)}
                      class="relative flex items-baseline gap-x-3 py-2.5 pl-8 max-sm:flex-wrap"
                    >
                      <span
                        :if={dep.status == :ok}
                        class="absolute -left-[12px] top-[1.05rem] size-[18px] rounded-full border-[3px] border-v-ink bg-v-paper"
                      ></span>
                      <span
                        :if={dep.status == :outdated}
                        class="absolute -left-[12px] top-[1.05rem] size-[18px] rounded-full border-4 border-v-med bg-v-paper"
                      ></span>
                      <span
                        :if={dep.status == :vulnerable}
                        class={[
                          "absolute -left-[13px] top-[0.95rem] grid size-5 place-items-center rounded-[5px] border-2 border-v-paper",
                          sev_bg(dep.severity)
                        ]}
                      >
                        <.icon name="hero-x-mark-micro" class="size-3.5 text-white" />
                      </span>
                      <%!-- on a phone the versions and the severity go below the name, instead of squeezing it --%>
                      <span class={["min-w-0 flex-1", dep.severity && "max-sm:basis-full"]}>
                        <span class="block truncate text-base font-medium">{dep.name}</span>
                        <span :if={via_text(dep)} class="block text-xs text-v-muted">
                          {via_text(dep)}
                        </span>
                      </span>
                      <span class="font-mono text-[13px] text-v-muted">
                        {dep.installed}<span :if={dep.status != :ok} class="font-semibold text-v-ink"> → {dep.latest}</span>
                      </span>
                      <span
                        :if={dep.severity}
                        class={[
                          "w-[4.6rem] rounded-md px-1.5 py-0.5 text-center text-[11px] font-bold uppercase tracking-wide",
                          sev_chip(dep.severity)
                        ]}
                      >
                        {sev_label(dep.severity)}
                      </span>

                      <span
                        :if={dep.status == :ok}
                        class="w-[4.6rem] text-center text-[11px] uppercase tracking-wide text-v-muted max-sm:sr-only"
                      >
                        {gettext("up to date")}
                      </span>
                    </li>
                  </ol>
                </div>
              </div>
              <p
                :if={@selected.deps_total > length(@selected.deps)}
                id="deps-more"
                class="mt-4 text-sm text-v-muted"
              >
                {gettext(
                  "Showing %{shown} of %{total} dependencies (findings and direct ones first). The full list is available over MCP.",
                  shown: length(@selected.deps),
                  total: @selected.deps_total
                )}
              </p>
            </div>
          </section>

          <section
            class="min-w-0 space-y-6 lg:sticky lg:top-6 lg:self-start"
            aria-label={gettext("Advisories and agent report")}
          >
            <div
              :if={@selected.findings != []}
              id="agent-report"
              class="rounded-3xl bg-v-ink p-6 text-v-paper"
            >
              <p class="text-xs font-semibold uppercase tracking-wider opacity-60">
                {gettext("Agent report · via MCP")}
              </p>
              <ul class="mt-4 space-y-6">
                <li :for={f <- @selected.findings}>
                  <p class="text-xs opacity-60">{f.agent}</p>
                  <p class="mt-1 text-xl font-semibold leading-snug">{f.title}</p>
                  <p
                    phx-no-format
                    class="mt-2 line-clamp-4 whitespace-pre-wrap text-[15px] leading-relaxed opacity-80"
                    title={f.detail}
                  >{f.detail}</p>
                  <p
                    :if={f.command}
                    class="v-scroll mt-3 overflow-x-auto rounded-xl bg-white/10 px-3 py-2 font-mono text-xs"
                  >
                    {f.command}
                  </p>
                </li>
              </ul>
            </div>

            <div id="cves-panel" class="v-card p-6">
              <.panel_title color={@lc}>
                {gettext("Vulnerabilities")}
                <span class="font-mono text-v-muted">{length(@selected.cves)}</span>
              </.panel_title>
              <ul class="mt-5 divide-y divide-v-hair">
                <li
                  :for={{cve, i} <- Enum.with_index(sort_cves(@selected.cves))}
                  id={"cve-#{cve.id}"}
                  class={["py-4 first:pt-0", i >= 3 && "cve-extra hidden"]}
                >
                  <div class="flex flex-wrap items-center gap-x-3 gap-y-1">
                    <span class={[
                      "rounded-md px-2 py-0.5 text-xs font-bold uppercase tracking-wide",
                      sev_chip(cve.severity)
                    ]}>
                      {sev_label(cve.severity)}
                    </span>
                    <span class="font-mono text-[15px] font-semibold">{cve.advisory}</span>
                    <span class="text-sm text-v-muted">
                      {cve.package}<span :if={multiple_lines?(@selected)}> · {cve_line(@selected, cve).label}</span>
                    </span>
                  </div>
                  <p class="mt-2 line-clamp-2 text-[15px] leading-snug" title={cve.summary}>
                    {cve.summary}
                  </p>
                  <p
                    :if={cve.origin == "propagated"}
                    id={"cve-#{cve.id}-propagated"}
                    class="mt-2 rounded-xl bg-v-sunk px-3 py-2 text-xs text-v-muted"
                  >
                    {gettext("Propagated from")}
                    <strong class="text-v-ink">{cve.propagated_from}</strong>
                    · {if cve.confidence == "exact",
                      do: gettext("same version"),
                      else: gettext("version probably affected")}. {gettext(
                      "Still to be confirmed in this application's code."
                    )}
                  </p>
                  <p :if={cve.fixed_in} class="mt-2 flex items-center gap-2 font-mono text-[13px]">
                    <span class="text-v-crit">{cve.installed}</span>
                    <.icon name="hero-arrow-right-mini" class="size-4 text-v-muted" />
                    <span class="font-semibold text-v-ok">{cve.fixed_in}</span>
                    <span class="font-sans text-xs text-v-muted">{gettext("fixed version")}</span>
                  </p>
                  <p :if={!cve.fixed_in} class="mt-2 font-mono text-[13px]">
                    <span class="text-v-crit">{cve.installed}</span>
                    <span class="ml-2 font-sans text-xs text-v-muted">
                      {gettext("No fixed version published for this release.")}
                    </span>
                  </p>
                  <div class="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1">
                    <span class={[
                      "rounded-md px-2 py-0.5 text-xs font-semibold",
                      reach_chip(cve.reach)
                    ]}>
                      {reach_label(cve.reach)}
                    </span>
                    <details :if={cve.analyzed?} class="min-w-0 basis-full text-sm">
                      <summary class="cursor-pointer text-v-muted hover:text-v-ink">
                        {gettext("See analysis")}
                      </summary>
                      <p class="mt-2 rounded-xl bg-v-sunk px-3 py-2 leading-relaxed">
                        {cve.evidence}
                      </p>
                    </details>
                    <.ask_ai
                      :if={!cve.analyzed?}
                      id={"cve-#{cve.id}-ask"}
                      connected={@ai_connected?}
                      advisory={cve.advisory}
                      app={@selected.name}
                    />
                  </div>
                </li>
              </ul>
              <button
                :if={length(@selected.cves) > 3}
                type="button"
                id={"cves-toggle-#{List.first(@selected.cves).id}"}
                phx-click={
                  JS.toggle_class("hidden", to: "#cves-panel .cve-extra")
                  |> JS.toggle_class("hidden", to: "#cves-panel .cve-toggle-label")
                }
                class="mt-4 w-full rounded-full border border-v-hair px-4 py-2 text-sm hover:border-v-ink"
              >
                <span class="cve-toggle-label">
                  {gettext("Show %{count} more", count: length(@selected.cves) - 3)}
                </span>
                <span class="cve-toggle-label hidden">{gettext("Show less")}</span>
              </button>
              <p
                :if={@selected.cves == []}
                id="cves-empty"
                class="mt-5 flex items-center gap-3 rounded-2xl bg-v-ok/10 p-4 text-sm"
              >
                <.icon name="hero-shield-check" class="size-5 text-v-ok" />
                {gettext("Good service: no known vulnerability on this line.")}
              </p>
            </div>
          </section>
        </div>

        <%!-- Connections --%>
        <footer
          id="agents-panel"
          aria-label={gettext("AI agents")}
          class="v-card mt-6 grid gap-8 p-6 text-sm md:grid-cols-2"
        >
          <div>
            <h3 class="font-semibold">{gettext("Agents connected via MCP")} {@mcp_version}</h3>
            <p class="mt-1 max-w-[52ch] text-v-muted">
              {gettext(
                "Any compatible agent reads the inventory and reports back what is wrong and how to fix it."
              )}
            </p>
            <p :if={@agents == []} id="agents-none" class="mt-4 text-v-muted">
              {gettext("No AI access created yet. Create one in")} <.link
                navigate={~p"/tokens"}
                class="font-medium text-v-ink underline underline-offset-2"
              >
                Tokens
              </.link>.
            </p>
            <ul class="mt-4 flex flex-wrap gap-x-6 gap-y-2">
              <li :for={agent <- @agents} id={"agent-#{agent.id}"} class="flex items-center gap-2">
                <span class={["size-2 rounded-full", agent_dot(agent.state)]}></span>
                <span class="font-semibold">{agent.name}</span>
                <span class="text-v-muted">{agent.last}</span>
              </li>
            </ul>
          </div>
          <dl class="space-y-3">
            <div class="flex flex-wrap items-center gap-3">
              <dt class="w-20 text-v-muted">MCP</dt>
              <dd id="mcp-endpoint" class="rounded-lg bg-v-sunk px-3 py-1.5 font-mono text-xs">
                {@mcp_endpoint}
              </dd>
            </div>
          </dl>
        </footer>
      </main>
    </Layouts.app>
    """
  end
end
