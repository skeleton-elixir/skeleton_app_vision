defmodule AppWeb.TokensLive do
  @moduledoc """
  Cadastro de aplicações e dos acessos de IA (MCP), com geração de token. O token em texto puro
  aparece uma única vez, só na memória desta tela: depois de dispensado, não há como vê-lo de novo.
  """
  use AppWeb, :live_view

  alias App.{Agents, Inventory}
  alias App.Agents.AgentToken
  alias App.Inventory.Source

  @stacks [{"Elixir", "elixir"}, {"React", "react"}, {"React Native", "react_native"}]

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

  # ── aplicações ──────────────────────────────────────────────────────────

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
         |> put_flash(:info, "Repositório salvo.")
         |> stream_insert(:sources, Inventory.get_source_with_projects!(id))}

      {:error, changeset} ->
        {:noreply, put_flash(socket, :error, "Repositório inválido: #{first_error(changeset)}")}
    end
  end

  def handle_event("delete_source", %{"id" => id}, socket) do
    source = Inventory.get_source!(id)
    {:ok, _} = Inventory.delete_source(source)

    {:noreply,
     socket
     |> put_flash(:info, "Aplicação #{source.name} excluída, com todos os ambientes e achados.")
     |> stream_delete(:sources, source)}
  end

  # ── acesso de IA (MCP) ──────────────────────────────────────────────────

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

  # ── internos ────────────────────────────────────────────────────────────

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
      {"Segredo do CI (nunca no código do app)", env_snippet(token)},
      {"Instalar (pnpm)",
       ~s(pnpm add -D "git+https://github.com/skeleton-elixir/skeleton_app_vision.git#path:/libs/js")},
      {"Rodar no CI, depois do install", "pnpm exec skeleton-app-vision-report --env production"}
    ]
  end

  defp snippets(%{kind: :source, token: token}) do
    [
      {"Variável do app (qualquer ambiente)", env_snippet(token)},
      {"mix.exs",
       ~s({:skeleton_app_vision, github: "skeleton-elixir/skeleton_app_vision", sparse: "libs/elixir"})},
      {"config/config.exs", "config :skeleton_app_vision, otp_app: :nome_do_seu_app"}
    ]
  end

  defp snippets(%{kind: :agent, token: token}), do: mcp_snippets(token)

  @doc false
  # Como configurar um cliente MCP. Vale para o token real (logo após criar) e para o exemplo com
  # um marcador no lugar do token.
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
      {"Cursor e clientes com URL + cabeçalhos (mcp.json)", json},
      {"Claude Desktop (via mcp-remote)", desktop},
      {"Qualquer outro cliente MCP",
       "URL: #{url}\nTransporte: Streamable HTTP\nCabeçalho: Authorization: Bearer #{token}"}
    ]
  end

  defp first_error(%Ecto.Changeset{errors: [{_field, {message, _opts}} | _]}), do: message
  defp first_error(_), do: "confira o endereço"

  # o endereço sem o esquema, para caber na linha (https://github.com/org/repo -> github.com/org/repo)
  defp repo_label(url), do: url |> Source.repository_href() |> String.replace(~r{^https?://}, "")

  defp ago(nil), do: "nunca"

  defp ago(%DateTime{} = at) do
    seconds = DateTime.diff(DateTime.utc_now(), at)

    cond do
      seconds < 90 -> "agora há pouco"
      seconds < 3600 -> "há #{div(seconds, 60)} min"
      seconds < 86_400 -> "há #{div(seconds, 3600)} h"
      true -> "há #{div(seconds, 86_400)} dias"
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
          Tokens de acesso
        </h1>
        <p class="mt-3 max-w-[62ch] text-base leading-relaxed text-v-muted">
          Cadastre a aplicação e use o token na lib dela. O ambiente (dev, staging, production…) é a própria
          lib que informa, então
          <strong class="font-semibold text-v-ink">um token serve para todos os ambientes</strong>
          da aplicação.
        </p>

        <%!-- Token recém-criado: aparece uma vez --%>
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
                  {if @revealed.rotated?, do: "Novo token de", else: "Token criado para"} {@revealed.name}
                </h2>
                <p class="mt-1 max-w-[60ch] text-sm leading-relaxed opacity-75">
                  <strong class="font-semibold">Copie agora: ele não será mostrado de novo.</strong>
                  <span :if={@revealed.rotated?}>O token antigo já parou de valer; atualize as libs.</span>
                </p>
              </div>
              <button
                id="dismiss-token"
                type="button"
                phx-click="dismiss_token"
                class="rounded-full border border-white/30 px-4 py-1.5 text-sm transition-colors duration-200 hover:bg-white/10"
              >
                Já guardei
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
                class="shrink-0 rounded-xl bg-v-paper px-5 text-sm font-semibold text-v-ink transition-opacity duration-200 hover:opacity-90"
              >
                <span data-label>Copiar</span>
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
                    class="shrink-0 self-start rounded-xl border border-white/30 px-4 py-2.5 text-sm transition-colors duration-200 hover:bg-white/10"
                  >
                    <span data-label>Copiar</span>
                  </button>
                </dd>
              </div>
            </dl>
          </section>
        </div>

        <%!-- Aplicações --%>
        <section id="sources-panel" aria-labelledby="sources-title" class="v-card mt-8 p-6">
          <h2 id="sources-title" class="text-xl font-semibold">Aplicações</h2>
          <p class="mt-1 text-sm text-v-muted">
            Cada aplicação tem um token, usado pela lib dela para enviar o inventário.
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
              label="Nome da aplicação"
              placeholder="ex.: acme-api"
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
              label="Repositório (opcional)"
              placeholder="https://github.com/skeleton-elixir/nome"
              autocomplete="off"
              class={field_class()}
              error_class={field_error_class()}
            />
            <button
              id="create-source"
              type="submit"
              class="mt-[1.7rem] rounded-xl bg-v-ink px-5 py-2.5 text-[15px] font-semibold text-v-paper transition-opacity duration-200 hover:opacity-90"
            >
              Criar e gerar token
            </button>
          </.form>
          <p class="mt-2 text-sm text-v-muted">
            Repositório: só o link. Nenhuma senha ou token do GitHub é guardado.
          </p>

          <ul id="sources" phx-update="stream" class="mt-6 divide-y divide-v-hair">
            <li
              id="sources-empty"
              class="hidden py-6 text-sm text-v-muted only:block"
            >
              Nenhuma aplicação cadastrada ainda.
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
                        do: "editar repositório",
                        else: "adicionar repositório"}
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
                        placeholder="https://github.com/skeleton-elixir/nome"
                        autocomplete="off"
                        aria-label={"Repositório de #{source.name}"}
                        class={[field_class(), "py-2 text-sm"]}
                      />
                      <button
                        type="submit"
                        class="shrink-0 rounded-xl bg-v-ink px-5 text-sm font-semibold text-v-paper transition-opacity duration-200 hover:opacity-90"
                      >
                        Salvar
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
                            do: "Silenciar avisos de #{project.environment}",
                            else: "Ligar avisos de #{project.environment}"
                          )
                        }
                        title={
                          if(project.notify,
                            do: "Avisos ligados. Clique para silenciar.",
                            else: "Avisos silenciados. Clique para ligar."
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
                      Nenhum ambiente reportou ainda. Assim que a lib enviar, ele aparece aqui.
                    </li>
                  </ul>
                </div>

                <div class="flex gap-2">
                  <button
                    id={"rotate-#{source.id}"}
                    type="button"
                    phx-click="rotate_source"
                    phx-value-id={source.id}
                    data-confirm={"Gerar um token novo para #{source.name}? O atual para de valer na hora."}
                    class="rounded-full border border-v-hair px-4 py-1.5 text-sm transition-colors duration-200 hover:border-v-ink"
                  >
                    Renovar token
                  </button>
                  <button
                    id={"delete-#{source.id}"}
                    type="button"
                    phx-click="delete_source"
                    phx-value-id={source.id}
                    data-confirm={"Excluir #{source.name}? Apaga os ambientes, o inventário e os achados dela. Não dá para desfazer."}
                    class="rounded-full border border-v-hair px-4 py-1.5 text-sm text-v-crit transition-colors duration-200 hover:border-v-crit"
                  >
                    Excluir
                  </button>
                </div>
              </div>
            </li>
          </ul>
        </section>

        <%!-- Acesso de IA --%>
        <section id="agents-panel" aria-labelledby="agents-title" class="v-card mt-6 p-6">
          <h2 id="agents-title" class="text-xl font-semibold">Acesso de IA (MCP)</h2>
          <p class="mt-1 max-w-[64ch] text-sm leading-relaxed text-v-muted">
            Para conectar uma IA (Claude, GPT…) ao skeleton-app-vision: ela consulta o inventário e grava achados. É outro token,
            diferente do das aplicações, e <strong class="font-semibold text-v-ink">não é necessário para enviar dados</strong>.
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
              label="Nome (para você reconhecer)"
              placeholder="ex.: Claude do time"
              autocomplete="off"
              class={field_class()}
              error_class={field_error_class()}
            />
            <.input
              field={@agent_form[:scope]}
              type="select"
              label="Permissão"
              options={[{"Leitura e gravação", "write"}, {"Somente leitura", "read"}]}
              class={[field_class(), "v-select"]}
              error_class={field_error_class()}
            />
            <button
              id="create-agent"
              type="submit"
              class="mt-[1.7rem] rounded-xl bg-v-ink px-5 py-2.5 text-[15px] font-semibold text-v-paper transition-opacity duration-200 hover:opacity-90"
            >
              Criar acesso
            </button>
          </.form>

          <details
            id="mcp-examples"
            class="mt-5 rounded-2xl border border-v-hair bg-v-sunk/60 px-5 py-4"
          >
            <summary class="cursor-pointer text-[15px] font-semibold">
              Como configurar uma IA (exemplos)
            </summary>
            <p class="mt-3 max-w-[64ch] text-sm leading-relaxed text-v-muted">
              O servidor MCP do skeleton-app-vision usa
              <strong class="font-semibold text-v-ink">Streamable HTTP</strong>
              com o token no cabeçalho <code class="font-mono text-v-ink">Authorization: Bearer</code>. Troque
              <code class="font-mono text-v-ink">SEU_TOKEN</code> pelo token do acesso que você criou.
            </p>
            <dl class="mt-4 space-y-4">
              <div :for={{{label, text}, i} <- Enum.with_index(mcp_snippets("SEU_TOKEN"))}>
                <dt class="text-xs font-semibold uppercase tracking-wider text-v-muted">{label}</dt>
                <dd class="mt-1.5 flex items-stretch gap-2">
                  <pre class="v-scroll min-w-0 flex-1 select-all overflow-x-auto whitespace-pre-wrap break-all rounded-xl bg-v-ink px-4 py-3 font-mono text-[13px] leading-relaxed text-v-paper">{text}</pre>
                  <button
                    id={"copy-example-#{i}"}
                    type="button"
                    phx-hook=".CopyButton"
                    phx-update="ignore"
                    data-copy={text}
                    class="shrink-0 self-start rounded-xl border border-v-hair bg-v-paper px-4 py-2.5 text-sm transition-colors duration-200 hover:border-v-ink"
                  >
                    <span data-label>Copiar</span>
                  </button>
                </dd>
              </div>
            </dl>
            <p class="mt-4 max-w-[64ch] text-sm leading-relaxed text-v-muted">
              O servidor também oferece a skill
              <code class="font-mono text-v-ink">skeleton-app-vision-security-review</code>
              para clientes que suportam skills por MCP, e as ferramentas <code class="font-mono text-v-ink">list_applications</code>,
              <code class="font-mono text-v-ink">list_findings</code>
              e <code class="font-mono text-v-ink">submit_findings</code>, entre outras.
            </p>
          </details>

          <p class="mt-4 text-sm text-v-muted">
            O token completo só aparece <strong class="font-semibold text-v-ink">no momento em que é criado</strong>;
            depois fica só o prefixo. Se perder, use <strong class="font-semibold text-v-ink">Renovar token</strong>.
          </p>

          <ul id="agents" phx-update="stream" class="mt-4 divide-y divide-v-hair">
            <li id="agents-empty" class="hidden py-6 text-sm text-v-muted only:block">
              Nenhum acesso de IA criado.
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
                    {if agent.scope == "read", do: "somente leitura", else: "leitura e gravação"}
                  </span>
                  <span
                    :if={agent.revoked_at}
                    class="rounded-md bg-v-crit/10 px-2 py-0.5 text-xs font-semibold text-v-crit"
                  >
                    revogado
                  </span>
                </p>
                <p class="mt-1 text-sm text-v-muted">Último uso: {ago(agent.last_used_at)}</p>
              </div>
              <div :if={!agent.revoked_at} class="flex gap-2">
                <button
                  id={"rotate-agent-#{agent.id}"}
                  type="button"
                  phx-click="rotate_agent"
                  phx-value-id={agent.id}
                  data-confirm={"Gerar um token novo para #{agent.name}? O atual para de valer na hora e a IA precisa ser reconfigurada."}
                  class="rounded-full border border-v-hair px-4 py-1.5 text-sm transition-colors duration-200 hover:border-v-ink"
                >
                  Renovar token
                </button>
                <button
                  id={"revoke-#{agent.id}"}
                  type="button"
                  phx-click="revoke_agent"
                  phx-value-id={agent.id}
                  data-confirm={"Revogar o acesso de #{agent.name}? A IA perde o acesso na hora."}
                  class="rounded-full border border-v-hair px-4 py-1.5 text-sm text-v-crit transition-colors duration-200 hover:border-v-crit"
                >
                  Revogar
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
                label.textContent = "Copiado"
              } catch (_error) {
                label.textContent = "Selecione e copie"
              }
              setTimeout(() => (label.textContent = "Copiar"), 1800)
            })
          }
        }
      </script>
    </Layouts.app>
    """
  end
end
