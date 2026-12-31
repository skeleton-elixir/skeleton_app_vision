defmodule AppWeb.TokensLive do
  @moduledoc """
  Registration of applications and AI accesses (MCP), with token generation. The plain-text token
  is shown only once, held only in this screen's memory: once dismissed, there is no way to see it again.
  """
  use AppWeb, :live_view

  alias App.{Agents, Inventory}
  alias App.Agents.AgentToken
  alias App.Inventory.Source

  @stacks [
    {"Elixir", "elixir"},
    {"React", "react"},
    {"React Native", "react_native"},
    {"Python", "python"},
    {"Ruby", "ruby"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Tokens")
     |> assign(:revealed, nil)
     |> assign(:stacks, @stacks)
     |> assign_source_form(Inventory.change_source(%Source{stack: "elixir"}))
     |> assign_agent_form(Agents.change_token())
     |> stream(:sources, Inventory.list_sources())
     |> stream(:agents, Agents.list_tokens())}
  end

  # ── applications ────────────────────────────────────────────────────────

  @impl true
  def handle_event("validate_source", %{"source" => params}, socket) do
    changeset = %Source{} |> Inventory.change_source(params) |> Map.put(:action, :validate)
    {:noreply, assign_source_form(socket, changeset)}
  end

  def handle_event("create_source", %{"source" => params}, socket) do
    case Inventory.create_source(params) do
      {:ok, source, token} ->
        {:noreply,
         socket
         |> reveal(:source, source.name, token, stack: source.stack)
         |> assign_source_form(Inventory.change_source(%Source{stack: source.stack}))
         |> stream_insert(:sources, Inventory.get_source_with_projects!(source.id), at: 0)}

      {:error, changeset} ->
        {:noreply, assign_source_form(socket, changeset)}
    end
  end

  def handle_event("rotate_source", %{"id" => id}, socket) do
    {:ok, source, token} = id |> Inventory.get_source!() |> Inventory.rotate_source_token()

    {:noreply,
     socket
     |> reveal(:source, source.name, token, rotated?: true, stack: source.stack)
     |> stream_insert(:sources, Inventory.get_source_with_projects!(source.id))}
  end

  def handle_event("update_repository", %{"source_id" => id, "repository_url" => url}, socket) do
    source = Inventory.get_source!(id)

    case Inventory.update_source_repository(source, url) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Repository saved."))
         |> stream_insert(:sources, Inventory.get_source_with_projects!(id))}

      {:error, changeset} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Invalid repository: %{error}", error: first_error(changeset))
         )}
    end
  end

  def handle_event("delete_source", %{"id" => id}, socket) do
    source = Inventory.get_source!(id)
    {:ok, _} = Inventory.delete_source(source)

    {:noreply,
     socket
     |> put_flash(
       :info,
       gettext("Application %{name} deleted, with all its environments and findings.",
         name: source.name
       )
     )
     |> stream_delete(:sources, source)}
  end

  # ── AI access (MCP) ─────────────────────────────────────────────────────

  def handle_event("validate_agent", %{"agent_token" => params}, socket) do
    changeset = %AgentToken{} |> Agents.change_token(params) |> Map.put(:action, :validate)
    {:noreply, assign_agent_form(socket, changeset)}
  end

  def handle_event("create_agent", %{"agent_token" => params}, socket) do
    case Agents.create_token(params) do
      {:ok, agent, token} ->
        {:noreply,
         socket
         |> reveal(:agent, agent.name, token)
         |> assign_agent_form(Agents.change_token())
         |> stream_insert(:agents, agent, at: 0)}

      {:error, changeset} ->
        {:noreply, assign_agent_form(socket, changeset)}
    end
  end

  def handle_event("toggle_notify", %{"id" => id}, socket) do
    project = Inventory.get_project!(id)
    {:ok, project} = Inventory.set_project_notify(project, !project.notify)

    {:noreply,
     stream_insert(socket, :sources, Inventory.get_source_with_projects!(project.source_id))}
  end

  def handle_event("rotate_agent", %{"id" => id}, socket) do
    {:ok, agent, token} = id |> Agents.get_token!() |> Agents.rotate_token()

    {:noreply,
     socket
     |> reveal(:agent, agent.name, token, rotated?: true)
     |> stream_insert(:agents, agent)}
  end

  def handle_event("revoke_agent", %{"id" => id}, socket) do
    {:ok, agent} = id |> Agents.get_token!() |> Agents.revoke()
    {:noreply, stream_insert(socket, :agents, agent)}
  end

  def handle_event("dismiss_token", _params, socket),
    do: {:noreply, assign(socket, :revealed, nil)}

  # ── internals ───────────────────────────────────────────────────────────

  defp reveal(socket, kind, name, token, opts \\ []) do
    assign(socket, :revealed, %{
      kind: kind,
      name: name,
      token: token,
      stack: opts[:stack],
      rotated?: opts[:rotated?] || false
    })
  end

  defp assign_source_form(socket, changeset), do: assign(socket, :source_form, to_form(changeset))
  defp assign_agent_form(socket, changeset), do: assign(socket, :agent_form, to_form(changeset))

  defp env_snippet(token),
    do: "SKELETON_APP_VISION_URL=#{AppWeb.Endpoint.url()}\nSKELETON_APP_VISION_TOKEN=#{token}"

  defp snippets(%{kind: :source, stack: stack, token: token})
       when stack in ["react", "react_native"] do
    [
      {gettext("CI secret (never in the app code)"), env_snippet(token)},
      {gettext("Install (pnpm)"), "pnpm add -D skeleton-app-vision-report"},
      {gettext("Run in CI, after install"),
       "pnpm exec skeleton-app-vision-report --env production"}
    ]
  end

  defp snippets(%{kind: :source, stack: "python", token: token}) do
    [
      {gettext("App variable (any environment)"), env_snippet(token)},
      {gettext("Install"), "pip install skeleton-app-vision"},
      {gettext("Call once when the application starts"),
       "import skeleton_app_vision\nskeleton_app_vision.report_in_background()"}
    ]
  end

  defp snippets(%{kind: :source, stack: "ruby", token: token}) do
    [
      {gettext("App variable (any environment)"), env_snippet(token)},
      {gettext("Install"), "bundle add skeleton_app_vision"},
      {gettext("Call once when the application starts"), "SkeletonAppVision.report_in_background"}
    ]
  end

  defp snippets(%{kind: :source, token: token}) do
    [
      {gettext("App variable (any environment)"), env_snippet(token)},
      {"mix.exs", ~s({:skeleton_app_vision, "~> 0.1"})},
      {"config/config.exs", "config :skeleton_app_vision, otp_app: :your_app_name"}
    ]
  end

  defp snippets(%{kind: :agent, token: token}), do: mcp_snippets(token)

  @doc false
  # How to configure an MCP client. Works for the real token (right after creation) and for the example
  # with a placeholder instead of the token.
  def mcp_snippets(token) do
    url = AppWeb.Endpoint.url() <> "/mcp"

    json =
      Jason.encode!(
        %{
          "mcpServers" => %{
            "skeleton-app-vision" => %{
              "url" => url,
              "headers" => %{"Authorization" => "Bearer " <> token}
            }
          }
        },
        pretty: true
      )

    desktop =
      Jason.encode!(
        %{
          "mcpServers" => %{
            "skeleton-app-vision" => %{
              "command" => "npx",
              "args" => ["-y", "mcp-remote", url, "--header", "Authorization: Bearer " <> token]
            }
          }
        },
        pretty: true
      )

    [
      {"Claude Code (terminal)",
       ~s(claude mcp add --transport http skeleton-app-vision #{url} --header "Authorization: Bearer #{token}")},
      {gettext("Cursor and clients with URL + headers (mcp.json)"), json},
      {gettext("Claude Desktop (via mcp-remote)"), desktop},
      {gettext("Any other MCP client"),
       gettext("URL: %{url}\nTransport: Streamable HTTP\nHeader: Authorization: Bearer %{token}",
         url: url,
         token: token
       )}
    ]
  end

  defp first_error(%Ecto.Changeset{errors: [{_field, error} | _]}), do: translate_error(error)
  defp first_error(_), do: gettext("check the address")

  # the address without the scheme, to fit on the line (https://github.com/org/repo -> github.com/org/repo)
  defp repo_label(url), do: url |> Source.repository_href() |> String.replace(~r{^https?://}, "")

  defp ago(nil), do: gettext("never")

  defp ago(%DateTime{} = at) do
    seconds = DateTime.diff(DateTime.utc_now(), at)

    cond do
      seconds < 90 -> gettext("just now")
      seconds < 3600 -> gettext("%{count} min ago", count: div(seconds, 60))
      seconds < 86_400 -> gettext("%{count} h ago", count: div(seconds, 3600))
      true -> ngettext("%{count} day ago", "%{count} days ago", div(seconds, 86_400))
    end
  end

  defp stack_label(stack), do: stack |> then(&List.keyfind(@stacks, &1, 1)) |> elem(0)

  defp field_class,
    do:
      "w-full rounded-xl border border-v-hair bg-v-paper px-3.5 py-2.5 text-[15px] placeholder:text-v-muted/60 focus:border-v-ink focus:outline-none"

  defp field_error_class, do: "border-v-crit focus:border-v-crit"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.site_header active={:tokens} />

      <main class="mx-auto max-w-[1240px] px-6 pb-24">
        <h1 class="max-w-[22ch] text-balance text-[2.2rem] font-semibold leading-[1.05] sm:text-[2.8rem]">
          {gettext("Access tokens")}
        </h1>
        <p class="mt-3 max-w-[62ch] text-base leading-relaxed text-v-muted">
          {gettext(
            "Register the application and use the token in its lib. The lib itself reports the environment (dev, staging, production…), so"
          )}
          <strong class="font-semibold text-v-ink">{gettext("one token works for every environment")}</strong>
          {gettext("of the application.")}
        </p>

        <%!-- Freshly created token: shown once --%>
        <%!-- A dialog, so the token shows up wherever the person clicked. It only closes on the button. --%>
        <div
          :if={@revealed}
          id="revealed-overlay"
          class="fixed inset-0 z-40 grid place-items-center overflow-y-auto bg-black/60 p-4"
        >
          <section
            id="revealed-token"
            role="dialog"
            aria-modal="true"
            aria-labelledby="revealed-title"
            class="max-h-[90dvh] w-full max-w-[760px] overflow-y-auto rounded-3xl bg-v-ink p-6 text-v-paper"
          >
            <div class="flex flex-wrap items-start justify-between gap-4">
              <div>
                <h2 id="revealed-title" class="text-xl font-semibold">
                  {if @revealed.rotated?,
                    do: gettext("New token for"),
                    else: gettext("Token created for")} {@revealed.name}
                </h2>
                <p class="mt-1 max-w-[60ch] text-sm leading-relaxed opacity-75">
                  <strong class="font-semibold">{gettext("Copy it now: it will not be shown again.")}</strong>
                  <span :if={@revealed.rotated?}>{gettext(
                    "The old token no longer works; update the libs."
                  )}</span>
                </p>
              </div>
              <button
                id="dismiss-token"
                type="button"
                phx-click="dismiss_token"
                class="rounded-full border border-white/30 px-4 py-1.5 text-sm transition-colors duration-200 hover:bg-white/10"
              >
                {gettext("I have saved it")}
              </button>
            </div>

            <div class="mt-5 flex items-stretch gap-2">
              <code
                id="revealed-token-value"
                class="min-w-0 flex-1 select-all break-all rounded-xl bg-white/10 px-4 py-3 font-mono text-[15px]"
              >
                {@revealed.token}
              </code>
              <button
                id={"copy-token-#{String.slice(@revealed.token, 0, 8)}"}
                type="button"
                phx-hook=".CopyButton"
                phx-update="ignore"
                phx-mounted={JS.focus()}
                data-copy={@revealed.token}
                data-copied={gettext("Copied")}
                data-failed={gettext("Select and copy")}
                data-idle={gettext("Copy")}
                class="shrink-0 rounded-xl bg-v-paper px-5 text-sm font-semibold text-v-ink transition-opacity duration-200 hover:opacity-90"
              >
                <span data-label>{gettext("Copy")}</span>
              </button>
            </div>

            <dl class="mt-6 space-y-4">
              <div :for={{{label, text}, i} <- Enum.with_index(snippets(@revealed))}>
                <dt class="text-xs font-semibold uppercase tracking-wider opacity-60">{label}</dt>
                <dd class="mt-1.5 flex items-stretch gap-2">
                  <pre class="v-scroll min-w-0 flex-1 select-all overflow-x-auto whitespace-pre-wrap break-all rounded-xl bg-white/10 px-4 py-3 font-mono text-[13px] leading-relaxed">{text}</pre>
                  <button
                    id={"copy-snippet-#{String.slice(@revealed.token, 0, 8)}-#{i}"}
                    type="button"
                    phx-hook=".CopyButton"
                    phx-update="ignore"
                    data-copy={text}
                    data-copied={gettext("Copied")}
                    data-failed={gettext("Select and copy")}
                    data-idle={gettext("Copy")}
                    class="shrink-0 self-start rounded-xl border border-white/30 px-4 py-2.5 text-sm transition-colors duration-200 hover:bg-white/10"
                  >
                    <span data-label>{gettext("Copy")}</span>
                  </button>
                </dd>
              </div>
            </dl>
          </section>
        </div>

        <%!-- Applications --%>
        <section id="sources-panel" aria-labelledby="sources-title" class="v-card mt-8 p-6">
          <h2 id="sources-title" class="text-xl font-semibold">{gettext("Applications")}</h2>
          <p class="mt-1 text-sm text-v-muted">
            {gettext("Each application has one token, used by its lib to send the inventory.")}
          </p>

          <.form
            for={@source_form}
            id="source-form"
            phx-change="validate_source"
            phx-submit="create_source"
            class="mt-5 grid items-start gap-x-3 gap-y-1 sm:grid-cols-[1fr_12rem]"
          >
            <.input
              field={@source_form[:name]}
              label={gettext("Application name")}
              placeholder={gettext("e.g. acme-api")}
              autocomplete="off"
              class={field_class()}
              error_class={field_error_class()}
            />
            <.input
              field={@source_form[:stack]}
              type="select"
              label="Stack"
              options={@stacks}
              class={[field_class(), "v-select"]}
              error_class={field_error_class()}
            />
            <.input
              field={@source_form[:repository_url]}
              label={gettext("Repository (optional)")}
              placeholder="https://github.com/skeleton-elixir/name"
              autocomplete="off"
              class={field_class()}
              error_class={field_error_class()}
            />
            <button
              id="create-source"
              type="submit"
              class="mt-[1.7rem] rounded-xl bg-v-ink px-5 py-2.5 text-[15px] font-semibold text-v-paper transition-opacity duration-200 hover:opacity-90"
            >
              {gettext("Create and generate token")}
            </button>
          </.form>
          <p class="mt-2 text-sm text-v-muted">
            {gettext("Repository: the link only. No GitHub password or token is stored.")}
          </p>

          <ul id="sources" phx-update="stream" class="mt-6 divide-y divide-v-hair">
            <li
              id="sources-empty"
              class="hidden py-6 text-sm text-v-muted only:block"
            >
              {gettext("No application registered yet.")}
            </li>
            <li :for={{dom_id, source} <- @streams.sources} id={dom_id} class="py-5">
              <div class="flex flex-wrap items-start justify-between gap-x-6 gap-y-3">
                <div class="min-w-0 flex-1">
                  <p class="flex flex-wrap items-center gap-x-3 gap-y-1">
                    <span class="text-[17px] font-semibold">{source.name}</span>
                    <span class="rounded-md bg-v-sunk px-2 py-0.5 text-xs text-v-muted">
                      {stack_label(source.stack)}
                    </span>
                  </p>

                  <p class="mt-1.5 flex flex-wrap items-center gap-x-4 gap-y-1 text-sm text-v-muted">
                    <span class="font-mono text-xs">{source.token_prefix}…</span>
                    <a
                      :if={Source.repository_href(source.repository_url)}
                      id={"#{dom_id}-repo-link"}
                      href={Source.repository_href(source.repository_url)}
                      target="_blank"
                      rel="noopener noreferrer"
                      class="inline-flex items-center gap-1 transition-colors duration-200 hover:text-v-ink"
                    >
                      <.icon name="hero-arrow-top-right-on-square-mini" class="size-3.5" />
                      {repo_label(source.repository_url)}
                    </a>
                    <button
                      type="button"
                      phx-click={JS.toggle(to: "#repo-edit-#{source.id}")}
                      class="underline-offset-4 transition-colors duration-200 hover:text-v-ink hover:underline"
                    >
                      {if source.repository_url,
                        do: gettext("edit repository"),
                        else: gettext("add repository")}
                    </button>
                  </p>

                  <div id={"repo-edit-#{source.id}"} class="mt-3 hidden max-w-[34rem]">
                    <form
                      id={"repo-form-#{source.id}"}
                      phx-submit={
                        JS.push("update_repository") |> JS.hide(to: "#repo-edit-#{source.id}")
                      }
                      class="flex gap-2"
                    >
                      <input type="hidden" name="source_id" value={source.id} />
                      <input
                        type="text"
                        name="repository_url"
                        value={source.repository_url}
                        placeholder="https://github.com/skeleton-elixir/name"
                        autocomplete="off"
                        aria-label={gettext("Repository of %{name}", name: source.name)}
                        class={[field_class(), "py-2 text-sm"]}
                      />
                      <button
                        type="submit"
                        class="shrink-0 rounded-xl bg-v-ink px-5 text-sm font-semibold text-v-paper transition-opacity duration-200 hover:opacity-90"
                      >
                        {gettext("Save")}
                      </button>
                    </form>
                  </div>

                  <ul class="mt-3 flex flex-wrap gap-2">
                    <li
                      :for={project <- source.projects}
                      id={"#{dom_id}-env-#{project.environment}"}
                      class="flex items-center gap-2 rounded-full border border-v-hair py-1 pl-3 pr-1 text-sm"
                    >
                      <span class="font-semibold">{project.environment}</span>
                      <span class="text-v-muted">· {ago(project.last_seen_at)}</span>
                      <button
                        id={"notify-#{project.id}"}
                        type="button"
                        phx-click="toggle_notify"
                        phx-value-id={project.id}
                        aria-pressed={to_string(project.notify)}
                        aria-label={
                          if(project.notify,
                            do: gettext("Mute alerts for %{env}", env: project.environment),
                            else: gettext("Turn on alerts for %{env}", env: project.environment)
                          )
                        }
                        title={
                          if(project.notify,
                            do: gettext("Alerts on. Click to mute."),
                            else: gettext("Alerts muted. Click to turn on.")
                          )
                        }
                        class={[
                          "grid size-7 place-items-center rounded-full transition-colors duration-200",
                          if(project.notify,
                            do: "text-v-ink hover:bg-v-sunk",
                            else: "bg-v-sunk text-v-muted hover:text-v-ink"
                          )
                        ]}
                      >
                        <.icon
                          name={
                            if(project.notify, do: "hero-bell-mini", else: "hero-bell-slash-mini")
                          }
                          class="size-4"
                        />
                      </button>
                    </li>
                    <li :if={source.projects == []} class="py-1 text-sm text-v-muted">
                      {gettext(
                        "No environment has reported yet. It shows up here as soon as the lib sends."
                      )}
                    </li>
                  </ul>
                </div>

                <div class="flex gap-2">
                  <button
                    id={"rotate-#{source.id}"}
                    type="button"
                    phx-click="rotate_source"
                    phx-value-id={source.id}
                    data-confirm={
                      gettext(
                        "Generate a new token for %{name}? The current one stops working immediately.",
                        name: source.name
                      )
                    }
                    class="rounded-full border border-v-hair px-4 py-1.5 text-sm transition-colors duration-200 hover:border-v-ink"
                  >
                    {gettext("Rotate token")}
                  </button>
                  <button
                    id={"delete-#{source.id}"}
                    type="button"
                    phx-click="delete_source"
                    phx-value-id={source.id}
                    data-confirm={
                      gettext(
                        "Delete %{name}? This removes its environments, inventory and findings. It cannot be undone.",
                        name: source.name
                      )
                    }
                    class="rounded-full border border-v-hair px-4 py-1.5 text-sm text-v-crit transition-colors duration-200 hover:border-v-crit"
                  >
                    {gettext("Delete")}
                  </button>
                </div>
              </div>
            </li>
          </ul>
        </section>

        <%!-- AI access --%>
        <section id="agents-panel" aria-labelledby="agents-title" class="v-card mt-6 p-6">
          <h2 id="agents-title" class="text-xl font-semibold">{gettext("AI access (MCP)")}</h2>
          <p class="mt-1 max-w-[64ch] text-sm leading-relaxed text-v-muted">
            {gettext(
              "To connect an AI (Claude, GPT…) to skeleton-app-vision: it reads the inventory and records findings. This is a different token from the applications' one, and it"
            )} <strong class="font-semibold text-v-ink">{gettext("is not needed to send data")}</strong>.
          </p>

          <.form
            for={@agent_form}
            id="agent-form"
            phx-change="validate_agent"
            phx-submit="create_agent"
            class="mt-5 grid items-start gap-3 sm:grid-cols-[1fr_15rem_auto]"
          >
            <.input
              field={@agent_form[:name]}
              label={gettext("Name (so you can recognize it)")}
              placeholder={gettext("e.g. Team Claude")}
              autocomplete="off"
              class={field_class()}
              error_class={field_error_class()}
            />
            <.input
              field={@agent_form[:scope]}
              type="select"
              label={gettext("Permission")}
              options={[{gettext("Read and write"), "write"}, {gettext("Read only"), "read"}]}
              class={[field_class(), "v-select"]}
              error_class={field_error_class()}
            />
            <button
              id="create-agent"
              type="submit"
              class="mt-[1.7rem] rounded-xl bg-v-ink px-5 py-2.5 text-[15px] font-semibold text-v-paper transition-opacity duration-200 hover:opacity-90"
            >
              {gettext("Create access")}
            </button>
          </.form>

          <details
            id="mcp-examples"
            class="mt-5 rounded-2xl border border-v-hair bg-v-sunk/60 px-5 py-4"
          >
            <summary class="cursor-pointer text-[15px] font-semibold">
              {gettext("How to configure an AI (examples)")}
            </summary>
            <p class="mt-3 max-w-[64ch] text-sm leading-relaxed text-v-muted">
              {gettext("The skeleton-app-vision MCP server uses")}
              <strong class="font-semibold text-v-ink">Streamable HTTP</strong>
              {gettext("with the token in the header")} <code class="font-mono text-v-ink">Authorization: Bearer</code>. {gettext(
                "Replace"
              )}
              <code class="font-mono text-v-ink">YOUR_TOKEN</code> {gettext(
                "with the token of the access you created."
              )}
            </p>
            <dl class="mt-4 space-y-4">
              <div :for={{{label, text}, i} <- Enum.with_index(mcp_snippets("YOUR_TOKEN"))}>
                <dt class="text-xs font-semibold uppercase tracking-wider text-v-muted">{label}</dt>
                <dd class="mt-1.5 flex items-stretch gap-2">
                  <pre class="v-scroll min-w-0 flex-1 select-all overflow-x-auto whitespace-pre-wrap break-all rounded-xl bg-v-ink px-4 py-3 font-mono text-[13px] leading-relaxed text-v-paper">{text}</pre>
                  <button
                    id={"copy-example-#{i}"}
                    type="button"
                    phx-hook=".CopyButton"
                    phx-update="ignore"
                    data-copy={text}
                    data-copied={gettext("Copied")}
                    data-failed={gettext("Select and copy")}
                    data-idle={gettext("Copy")}
                    class="shrink-0 self-start rounded-xl border border-v-hair bg-v-paper px-4 py-2.5 text-sm transition-colors duration-200 hover:border-v-ink"
                  >
                    <span data-label>{gettext("Copy")}</span>
                  </button>
                </dd>
              </div>
            </dl>
            <p class="mt-4 max-w-[64ch] text-sm leading-relaxed text-v-muted">
              {gettext("The server also offers the skill")}
              <code class="font-mono text-v-ink">skeleton-app-vision-security-review</code>
              {gettext("to clients that support skills over MCP, and the tools")} <code class="font-mono text-v-ink">list_applications</code>,
              <code class="font-mono text-v-ink">list_findings</code>
              {gettext("and")} <code class="font-mono text-v-ink">submit_findings</code>, {gettext(
                "among others."
              )}
            </p>
          </details>

          <p class="mt-4 text-sm text-v-muted">
            {gettext("The full token is only shown")} <strong class="font-semibold text-v-ink">{gettext("when it is created")}</strong>; {gettext(
              "after that only the prefix remains. If you lose it, use"
            )} <strong class="font-semibold text-v-ink">{gettext("Rotate token")}</strong>.
          </p>

          <ul id="agents" phx-update="stream" class="mt-4 divide-y divide-v-hair">
            <li id="agents-empty" class="hidden py-6 text-sm text-v-muted only:block">
              {gettext("No AI access created.")}
            </li>
            <li
              :for={{dom_id, agent} <- @streams.agents}
              id={dom_id}
              class="flex flex-wrap items-center justify-between gap-x-6 gap-y-2 py-4"
            >
              <div>
                <p class="flex flex-wrap items-center gap-x-3 gap-y-1">
                  <span class="text-[17px] font-semibold">{agent.name}</span>
                  <span class="font-mono text-xs text-v-muted">{agent.token_prefix}…</span>
                  <span
                    id={"agent-scope-#{agent.id}"}
                    class="rounded-md bg-v-sunk px-2 py-0.5 text-xs text-v-muted"
                  >
                    {if agent.scope == "read",
                      do: gettext("read only"),
                      else: gettext("read and write")}
                  </span>
                  <span
                    :if={agent.revoked_at}
                    class="rounded-md bg-v-crit/10 px-2 py-0.5 text-xs font-semibold text-v-crit"
                  >
                    {gettext("revoked")}
                  </span>
                </p>
                <p class="mt-1 text-sm text-v-muted">
                  {gettext("Last used:")} {ago(agent.last_used_at)}
                </p>
              </div>
              <div :if={!agent.revoked_at} class="flex gap-2">
                <button
                  id={"rotate-agent-#{agent.id}"}
                  type="button"
                  phx-click="rotate_agent"
                  phx-value-id={agent.id}
                  data-confirm={
                    gettext(
                      "Generate a new token for %{name}? The current one stops working immediately and the AI must be reconfigured.",
                      name: agent.name
                    )
                  }
                  class="rounded-full border border-v-hair px-4 py-1.5 text-sm transition-colors duration-200 hover:border-v-ink"
                >
                  {gettext("Rotate token")}
                </button>
                <button
                  id={"revoke-#{agent.id}"}
                  type="button"
                  phx-click="revoke_agent"
                  phx-value-id={agent.id}
                  data-confirm={
                    gettext("Revoke %{name}'s access? The AI loses access immediately.",
                      name: agent.name
                    )
                  }
                  class="rounded-full border border-v-hair px-4 py-1.5 text-sm text-v-crit transition-colors duration-200 hover:border-v-crit"
                >
                  {gettext("Revoke")}
                </button>
              </div>
            </li>
          </ul>
        </section>
      </main>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".CopyButton">
        export default {
          mounted() {
            this.el.addEventListener("click", async () => {
              const label = this.el.querySelector("[data-label]")
              try {
                await navigator.clipboard.writeText(this.el.dataset.copy)
                label.textContent = this.el.dataset.copied
              } catch (_error) {
                label.textContent = this.el.dataset.failed
              }
              setTimeout(() => (label.textContent = this.el.dataset.idle), 1800)
            })
          }
        }
      </script>
    </Layouts.app>
    """
  end
end
