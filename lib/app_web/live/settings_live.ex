defmodule AppWeb.SettingsLive do
  @moduledoc """
  skeleton-app-vision settings. Today: the active webhook alerts (Slack, Discord, n8n...): the URL, what
  to alert on and how long an application may stay silent. The URL holds the webhook secret, so once saved
  it is only shown masked.
  """
  use AppWeb, :live_view

  alias App.{Notifier, Settings}

  @url ~r{^https?://[^\s/@]+\S*$}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Settings"))
     |> assign(:typed_url, nil)
     |> load()}
  end

  # ── events ───────────────────────────────────────────────────────────────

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
         |> put_flash(:info, gettext("Settings saved."))}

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
       :ok ->
         put_flash(socket, :info, gettext("Test message sent. Check the channel."))

       {:error, reason} ->
         put_flash(socket, :error, gettext("Could not send the test: %{reason}.", reason: reason))
     end}
  end

  def handle_event("remove_webhook", _params, socket) do
    Settings.delete("webhook_url")
    {:noreply, socket |> load() |> put_flash(:info, gettext("Webhook removed. Alerts stopped."))}
  end

  def handle_event("save_history", %{"history" => %{"versions" => versions}}, socket) do
    max = Settings.max_history_versions()

    case Integer.parse(String.trim(versions)) do
      {n, ""} when n >= 1 and n <= max ->
        Settings.put("history_versions", n)
        {:noreply, socket |> load() |> put_flash(:info, gettext("Settings saved."))}

      _ ->
        {:noreply,
         put_flash(socket, :error, gettext("Enter from 1 to %{max} versions.", max: max))}
    end
  end

  # ── data ─────────────────────────────────────────────────────────────────

  defp load(socket) do
    url = Settings.webhook_url()

    socket
    |> assign(:masked_url, Settings.mask(url))
    |> assign(:url_source, Settings.webhook_source())
    |> assign(
      :history_form,
      to_form(%{"versions" => to_string(Settings.history_versions())}, as: :history)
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
          do:
            {:webhook_url,
             {dgettext_noop("errors", "use the full webhook address (https://…)"), []}}
        ),
        case Integer.parse(String.trim(to_string(hours))) do
          {n, ""} when n in 1..720 -> nil
          _ -> {:stale_after_hours, {dgettext_noop("errors", "enter from 1 to 720 hours"), []}}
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

  # Readable checkbox: black when checked, dark border when not (the theme default vanishes on white).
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
          {gettext("Settings")}
        </h1>

        <section id="notifications-panel" class="v-card mt-8 max-w-[760px] p-6">
          <h2 class="text-xl font-semibold">{gettext("Alerts")}</h2>
          <p class="mt-1 max-w-[62ch] text-sm leading-relaxed text-v-muted">
            {gettext(
              "skeleton-app-vision sends a message to a channel when a critical or high finding shows up, and when an Elixir application stops reporting. It works with Slack, Discord, n8n and any service that accepts a webhook."
            )}
          </p>

          <p
            :if={@masked_url}
            id="webhook-current"
            class="mt-5 flex flex-wrap items-center gap-x-3 gap-y-2 rounded-2xl bg-v-sunk px-4 py-3 text-sm"
          >
            <.icon name="hero-bell-alert" class="size-5 text-v-ok" />
            <span>{gettext("Active webhook:")}</span>
            <code class="font-mono text-xs">{@masked_url}</code>
            <span :if={@url_source == :env} class="text-xs text-v-muted">
              {gettext("(comes from the stack's NOTIFY_WEBHOOK_URL variable)")}
            </span>
            <button
              :if={@url_source == :screen}
              id="remove-webhook"
              type="button"
              phx-click="remove_webhook"
              data-confirm={gettext("Remove the webhook? Alerts stop until you set up another one.")}
              class="ml-auto rounded-full border border-v-hair bg-v-paper px-3.5 py-1 text-sm text-v-crit transition-colors duration-200 hover:border-v-crit"
            >
              {gettext("Remove")}
            </button>
          </p>
          <p
            :if={!@masked_url}
            id="webhook-none"
            class="mt-5 flex items-center gap-3 rounded-2xl bg-v-sunk px-4 py-3 text-sm text-v-muted"
          >
            <.icon name="hero-bell-slash" class="size-5" /> {gettext(
              "No webhook configured: there are no alerts."
            )}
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
                  do: gettext("Replace the webhook (leave blank to keep it)"),
                  else: gettext("Webhook URL")
                )
              }
              placeholder="https://hooks.slack.com/services/…"
              autocomplete="off"
              class={field_class()}
              error_class={field_error_class()}
            />

            <fieldset class="space-y-3">
              <legend class="text-sm font-medium text-v-ink">{gettext("Alert when")}</legend>
              <.toggle
                field={@form[:notify_findings]}
                label={gettext("a critical or high finding shows up")}
              />
              <.toggle
                field={@form[:notify_stale]}
                label={gettext("an Elixir application stops reporting")}
              />
            </fieldset>

            <div class="max-w-[16rem]">
              <.input
                field={@form[:stale_after_hours]}
                type="number"
                label={gettext("Hours without reporting before alerting")}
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
                {gettext("Save")}
              </button>
              <button
                id="test-webhook"
                type="button"
                phx-click="test"
                class="rounded-xl border border-v-hair bg-v-paper px-5 py-2.5 text-[15px] transition-colors duration-200 hover:border-v-ink"
              >
                {gettext("Send test message")}
              </button>
            </div>
          </.form>

          <details
            id="webhook-howto"
            class="mt-6 rounded-2xl border border-v-hair bg-v-sunk/60 px-5 py-4"
          >
            <summary class="cursor-pointer text-[15px] font-semibold">
              {gettext("Where to get the webhook URL")}
            </summary>
            <dl class="mt-4 space-y-4 text-sm leading-relaxed">
              <div>
                <dt class="font-semibold">Slack</dt>
                <dd class="text-v-muted">
                  {gettext("Create an app at api.slack.com/apps, enable")} <em>Incoming Webhooks</em>, {gettext(
                    "add it to the channel and copy the URL"
                  )} ({gettext("starts with")} <code class="font-mono text-v-ink">https://hooks.slack.com/services/</code>).
                </dd>
              </div>
              <div>
                <dt class="font-semibold">Discord</dt>
                <dd class="text-v-muted">
                  {gettext("In the channel:")} <em>{gettext("Edit channel → Integrations → Webhooks → New webhook → Copy URL")}</em>.
                </dd>
              </div>
              <div>
                <dt class="font-semibold">n8n</dt>
                <dd class="text-v-muted">
                  {gettext("Add a node")} <em>Webhook</em>
                  {gettext("(POST method) and copy the")} <em>Production URL</em>. {gettext(
                    "skeleton-app-vision sends a JSON with the fields"
                  )} <code class="font-mono text-v-ink">text</code>
                  {gettext("and")} <code class="font-mono text-v-ink">content</code>, {gettext(
                    "and from there you decide where to send it."
                  )}
                </dd>
              </div>
            </dl>
            <p class="mt-4 text-sm text-v-muted">
              {gettext(
                "The URL holds the channel's secret: once saved, this screen only shows it masked."
              )}
            </p>
          </details>
        </section>

        <section id="history-panel" class="v-card mt-6 max-w-[760px] p-6">
          <h2 class="text-xl font-semibold">{gettext("History")}</h2>
          <p class="mt-1 max-w-[62ch] text-sm leading-relaxed text-v-muted">
            {gettext(
              "How many versions of each environment to keep, the current one included. Older ones are removed on the next report."
            )}
          </p>
          <.form
            for={@history_form}
            id="history-settings"
            phx-submit="save_history"
            class="mt-4 flex flex-wrap items-end gap-3"
          >
            <div class="w-40">
              <.input
                field={@history_form[:versions]}
                type="number"
                label={gettext("Versions")}
                min="1"
                max={Settings.max_history_versions()}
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
