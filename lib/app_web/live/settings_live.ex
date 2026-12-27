defmodule AppWeb.SettingsLive do
  @moduledoc """
  Configurações do skeleton-app-vision. Hoje: os avisos ativos por webhook (Slack, Discord, n8n...): a URL, o que
  avisar e o prazo de silêncio de uma aplicação. A URL contém o segredo do webhook, então depois de salva
  só aparece mascarada.
  """
  use AppWeb, :live_view

  alias App.{Notifier, Settings}

  @url ~r{^https?://[^\s/@]+\S*$}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Configurações")
     |> assign(:typed_url, nil)
     |> load()}
  end

  # ── eventos ──────────────────────────────────────────────────────────────

  @impl true
  def handle_event("validate", %{"settings" => params}, socket) do
    {:noreply,
     socket
     |> assign(:typed_url, blank_to_nil(params["webhook_url"]))
     |> assign(:form, to_form(params, as: :settings))}
  end

  def handle_event("save", %{"settings" => params}, socket) do
    url = blank_to_nil(params["webhook_url"])

    case validate(url, params["stale_after_hours"]) do
      :ok ->
        if url, do: Settings.put("webhook_url", url)
        Settings.put("notify_findings", flag(params["notify_findings"]))
        Settings.put("notify_stale", flag(params["notify_stale"]))
        Settings.put("stale_after_hours", String.trim(params["stale_after_hours"]))

        {:noreply,
         socket
         |> assign(:typed_url, nil)
         |> load()
         |> put_flash(:info, "Configurações salvas.")}

      {:error, errors} ->
        {:noreply, assign(socket, :form, to_form(params, as: :settings, errors: errors))}
    end
  end

  def handle_event("test", _params, socket) do
    typed = socket.assigns.typed_url

    result =
      if typed && Regex.match?(@url, typed),
        do: Notifier.send_test(typed),
        else: Notifier.send_test()

    {:noreply,
     case result do
       :ok -> put_flash(socket, :info, "Mensagem de teste enviada. Confira no canal.")
       {:error, reason} -> put_flash(socket, :error, "Não consegui enviar o teste: #{reason}.")
     end}
  end

  def handle_event("remove_webhook", _params, socket) do
    Settings.delete("webhook_url")
    {:noreply, socket |> load() |> put_flash(:info, "Webhook removido. Os avisos pararam.")}
  end

  def handle_event("save_history", %{"history" => %{"days" => days}}, socket) do
    case Integer.parse(String.trim(days)) do
      {n, ""} when n in 1..365 ->
        Settings.put("history_days", n)
        {:noreply, socket |> load() |> put_flash(:info, gettext("Settings saved."))}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Enter from 1 to 365 days."))}
    end
  end

  # ── dados ────────────────────────────────────────────────────────────────

  defp load(socket) do
    url = Settings.webhook_url()

    socket
    |> assign(:masked_url, Settings.mask(url))
    |> assign(:url_source, Settings.webhook_source())
    |> assign(
      :history_form,
      to_form(%{"days" => to_string(Settings.history_days())}, as: :history)
    )
    |> assign(
      :form,
      to_form(
        %{
          "webhook_url" => "",
          "notify_findings" => to_string(Settings.notify_findings?()),
          "notify_stale" => to_string(Settings.notify_stale?()),
          "stale_after_hours" => to_string(Settings.stale_after_hours())
        },
        as: :settings
      )
    )
  end

  defp validate(url, hours) do
    errors =
      [
        if(url && !Regex.match?(@url, url),
          do: {:webhook_url, {"use o endereço completo do webhook (https://…)", []}}
        ),
        case Integer.parse(String.trim(to_string(hours))) do
          {n, ""} when n in 1..720 -> nil
          _ -> {:stale_after_hours, {"informe de 1 a 720 horas", []}}
        end
      ]
      |> Enum.reject(&is_nil/1)

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp flag("true"), do: "true"
  defp flag(_), do: "false"

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(value) do
    case String.trim(value) do
      "" -> nil
      v -> v
    end
  end

  # Caixa de marcar legível: preta quando marcada, borda escura quando não (o padrão do tema some no branco).
  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true

  defp toggle(assigns) do
    assigns =
      assign(
        assigns,
        :checked,
        Phoenix.HTML.Form.normalize_value("checkbox", assigns.field.value)
      )

    ~H"""
    <label for={@field.id} class="flex cursor-pointer items-center gap-3 text-[15px] text-v-ink">
      <input type="hidden" name={@field.name} value="false" />
      <input
        type="checkbox"
        id={@field.id}
        name={@field.name}
        value="true"
        checked={@checked}
        class="size-5 shrink-0 cursor-pointer rounded-md accent-v-ink"
      />
      {@label}
    </label>
    """
  end

  defp field_class,
    do:
      "w-full rounded-xl border border-v-hair bg-v-paper px-3.5 py-2.5 text-[15px] placeholder:text-v-muted/60 focus:border-v-ink focus:outline-none"

  defp field_error_class, do: "border-v-crit focus:border-v-crit"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.site_header active={:settings} />

      <main class="mx-auto max-w-[1240px] px-6 pb-24">
        <h1 class="max-w-[22ch] text-balance text-[2.2rem] font-semibold leading-[1.05] sm:text-[2.8rem]">
          Configurações
        </h1>

        <section id="notifications-panel" class="v-card mt-8 max-w-[760px] p-6">
          <h2 class="text-xl font-semibold">Avisos</h2>
          <p class="mt-1 max-w-[62ch] text-sm leading-relaxed text-v-muted">
            O skeleton-app-vision manda uma mensagem para um canal quando surge um achado crítico ou alto, e quando uma
            aplicação Elixir para de reportar. Funciona com Slack, Discord, n8n e qualquer serviço que receba um webhook.
          </p>

          <p
            :if={@masked_url}
            id="webhook-current"
            class="mt-5 flex flex-wrap items-center gap-x-3 gap-y-2 rounded-2xl bg-v-sunk px-4 py-3 text-sm"
          >
            <.icon name="hero-bell-alert" class="size-5 text-v-ok" />
            <span>Webhook ativo:</span>
            <code class="font-mono text-xs">{@masked_url}</code>
            <span :if={@url_source == :env} class="text-xs text-v-muted">
              (vem da variável NOTIFY_WEBHOOK_URL da stack)
            </span>
            <button
              :if={@url_source == :screen}
              id="remove-webhook"
              type="button"
              phx-click="remove_webhook"
              data-confirm="Remover o webhook? Os avisos param até você configurar outro."
              class="ml-auto rounded-full border border-v-hair bg-v-paper px-3.5 py-1 text-sm text-v-crit transition-colors duration-200 hover:border-v-crit"
            >
              Remover
            </button>
          </p>
          <p
            :if={!@masked_url}
            id="webhook-none"
            class="mt-5 flex items-center gap-3 rounded-2xl bg-v-sunk px-4 py-3 text-sm text-v-muted"
          >
            <.icon name="hero-bell-slash" class="size-5" /> Nenhum webhook configurado: não há avisos.
          </p>

          <.form
            for={@form}
            id="settings-form"
            phx-change="validate"
            phx-submit="save"
            class="mt-5 space-y-4"
          >
            <.input
              field={@form[:webhook_url]}
              label={
                if(@masked_url,
                  do: "Trocar o webhook (deixe em branco para manter)",
                  else: "URL do webhook"
                )
              }
              placeholder="https://hooks.slack.com/services/…"
              autocomplete="off"
              class={field_class()}
              error_class={field_error_class()}
            />

            <fieldset class="space-y-3">
              <legend class="text-sm font-medium text-v-ink">Avisar quando</legend>
              <.toggle field={@form[:notify_findings]} label="surgir um achado crítico ou alto" />
              <.toggle field={@form[:notify_stale]} label="uma aplicação Elixir parar de reportar" />
            </fieldset>

            <div class="max-w-[16rem]">
              <.input
                field={@form[:stale_after_hours]}
                type="number"
                label="Horas sem reportar até avisar"
                min="1"
                max="720"
                class={field_class()}
                error_class={field_error_class()}
              />
            </div>

            <div class="flex flex-wrap items-center gap-3">
              <button
                id="save-settings"
                type="submit"
                class="rounded-xl bg-v-ink px-5 py-2.5 text-[15px] font-semibold text-v-paper transition-opacity duration-200 hover:opacity-90"
              >
                Salvar
              </button>
              <button
                id="test-webhook"
                type="button"
                phx-click="test"
                class="rounded-xl border border-v-hair bg-v-paper px-5 py-2.5 text-[15px] transition-colors duration-200 hover:border-v-ink"
              >
                Enviar mensagem de teste
              </button>
            </div>
          </.form>

          <details
            id="webhook-howto"
            class="mt-6 rounded-2xl border border-v-hair bg-v-sunk/60 px-5 py-4"
          >
            <summary class="cursor-pointer text-[15px] font-semibold">
              Onde conseguir a URL do webhook
            </summary>
            <dl class="mt-4 space-y-4 text-sm leading-relaxed">
              <div>
                <dt class="font-semibold">Slack</dt>
                <dd class="text-v-muted">
                  Crie um app em api.slack.com/apps, ative <em>Incoming Webhooks</em>, adicione ao canal e copie a URL
                  (começa com <code class="font-mono text-v-ink">https://hooks.slack.com/services/</code>).
                </dd>
              </div>
              <div>
                <dt class="font-semibold">Discord</dt>
                <dd class="text-v-muted">
                  No canal: <em>Editar canal → Integrações → Webhooks → Novo webhook → Copiar URL</em>.
                </dd>
              </div>
              <div>
                <dt class="font-semibold">n8n</dt>
                <dd class="text-v-muted">
                  Adicione um nó <em>Webhook</em>
                  (método POST) e copie a <em>Production URL</em>. O skeleton-app-vision envia
                  um JSON com os campos <code class="font-mono text-v-ink">text</code>
                  e <code class="font-mono text-v-ink">content</code>, e daí você decide para onde mandar.
                </dd>
              </div>
            </dl>
            <p class="mt-4 text-sm text-v-muted">
              A URL guarda o segredo do canal: depois de salva, aparece só mascarada nesta tela.
            </p>
          </details>
        </section>

        <section id="history-panel" class="v-card mt-6 max-w-[760px] p-6">
          <h2 class="text-xl font-semibold">{gettext("History")}</h2>
          <p class="mt-1 max-w-[62ch] text-sm leading-relaxed text-v-muted">
            {gettext("For how long to keep how each environment was before every change.")}
          </p>
          <.form
            for={@history_form}
            id="history-settings"
            phx-submit="save_history"
            class="mt-4 flex flex-wrap items-end gap-3"
          >
            <div class="w-40">
              <.input
                field={@history_form[:days]}
                type="number"
                label={gettext("Days")}
                min="1"
                max="365"
                class={field_class()}
                error_class={field_error_class()}
              />
            </div>
            <button
              type="submit"
              class="mb-2 rounded-xl bg-v-ink px-5 py-2.5 text-[15px] font-semibold text-v-paper"
            >
              {gettext("Save")}
            </button>
          </.form>
        </section>
      </main>
    </Layouts.app>
    """
  end
end
