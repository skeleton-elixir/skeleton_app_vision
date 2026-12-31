defmodule AppWeb.VisionComponents do
  @moduledoc "Interface pieces shared by the skeleton-app-vision pages."
  use Phoenix.Component
  use Phoenix.VerifiedRoutes, endpoint: AppWeb.Endpoint, router: AppWeb.Router
  use Gettext, backend: AppWeb.Gettext

  import AppWeb.CoreComponents, only: [icon: 1]

  attr :active, :atom, required: true, values: [:map, :findings, :history, :tokens, :settings]
  slot :aside, doc: "content on the right side of the header"

  def site_header(assigns) do
    ~H"""
    <header class="mx-auto flex max-w-[1240px] flex-wrap items-center gap-x-6 gap-y-3 px-6 py-6">
      <a href="/" class="flex items-center gap-3" aria-label="skeleton-app-vision">
        <%!-- translate: the text weighs ~1.2px below the center of the box; the logo moves down by the same so they look aligned --%>
        <svg viewBox="0 0 36 28" class="h-7 w-9 translate-y-[1.25px]" aria-hidden="true">
          <path d="M2 8 H34" stroke="var(--color-v-line-web)" stroke-width="5" stroke-linecap="round" />
          <path
            d="M2 20 H34"
            stroke="var(--color-v-line-api)"
            stroke-width="5"
            stroke-linecap="round"
          />
          <rect
            x="12"
            y="3"
            width="10"
            height="22"
            rx="5"
            class="fill-v-paper stroke-v-ink"
            stroke-width="2.5"
          />
        </svg>
        <span class="text-xl font-semibold">skeleton-app-vision</span>
      </a>

      <nav aria-label={gettext("Main")} class="flex items-center gap-1 text-[15px]">
        <.link
          navigate="/"
          id="nav-map"
          aria-current={if(@active == :map, do: "page")}
          class={[
            "rounded-full px-3.5 py-1.5 transition-colors duration-200",
            if(@active == :map,
              do: "bg-v-ink text-v-paper",
              else: "text-v-muted hover:bg-v-sunk hover:text-v-ink"
            )
          ]}
        >
          {gettext("Map")}
        </.link>
        <.link
          navigate="/findings"
          id="nav-findings"
          aria-current={if(@active == :findings, do: "page")}
          class={[
            "rounded-full px-3.5 py-1.5 transition-colors duration-200",
            if(@active == :findings,
              do: "bg-v-ink text-v-paper",
              else: "text-v-muted hover:bg-v-sunk hover:text-v-ink"
            )
          ]}
        >
          {gettext("Findings")}
        </.link>
        <.link
          navigate="/history"
          id="nav-history"
          aria-current={if(@active == :history, do: "page")}
          class={[
            "rounded-full px-3.5 py-1.5 transition-colors duration-200",
            if(@active == :history,
              do: "bg-v-ink text-v-paper",
              else: "text-v-muted hover:bg-v-sunk hover:text-v-ink"
            )
          ]}
        >
          {gettext("History")}
        </.link>
        <.link
          navigate="/tokens"
          id="nav-tokens"
          aria-current={if(@active == :tokens, do: "page")}
          class={[
            "rounded-full px-3.5 py-1.5 transition-colors duration-200",
            if(@active == :tokens,
              do: "bg-v-ink text-v-paper",
              else: "text-v-muted hover:bg-v-sunk hover:text-v-ink"
            )
          ]}
        >
          Tokens
        </.link>
      </nav>

      <div class="ml-auto flex items-center gap-4">
        {render_slot(@aside)}
        <.link
          navigate="/settings"
          id="nav-settings"
          aria-label={gettext("Settings")}
          title={gettext("Settings")}
          aria-current={if(@active == :settings, do: "page")}
          class={[
            "grid size-9 place-items-center rounded-full transition-colors duration-200",
            if(@active == :settings,
              do: "bg-v-ink text-v-paper",
              else: "text-v-muted hover:bg-v-sunk hover:text-v-ink"
            )
          ]}
        >
          <.icon name="hero-cog-6-tooth" class="size-5" />
        </.link>
        <.link
          :if={AppWeb.PanelSession.enabled?()}
          href="/logout"
          method="delete"
          id="nav-logout"
          class="text-sm text-v-muted hover:text-v-ink"
        >
          {gettext("Sign out")}
        </.link>
      </div>
    </header>
    """
  end

  @doc "Shown instead of an empty analysis: how to get one from the person's AI."
  attr :id, :string, required: true
  attr :connected, :boolean, required: true
  attr :advisory, :string, required: true
  attr :app, :string, required: true
  attr :class, :string, default: nil

  def ask_ai(%{connected: true} = assigns) do
    ~H"""
    <div id={@id} class={["min-w-0 basis-full rounded-xl bg-v-sunk px-3 py-2 text-sm", @class]}>
      <p class="text-v-muted">{gettext("No analysis yet. Your AI is connected: ask it.")}</p>
      <p class="mt-1 select-all font-mono text-[13px]">
        {gettext(
          "Analyze %{advisory} in the application %{app} and record the result in skeleton-app-vision.",
          advisory: @advisory,
          app: @app
        )}
      </p>
    </div>
    """
  end

  def ask_ai(assigns) do
    ~H"""
    <p id={@id} class={["min-w-0 basis-full rounded-xl bg-v-sunk px-3 py-2 text-sm", @class]}>
      {gettext("No analysis yet.")}
      <.link navigate={~p"/tokens"} class="font-semibold underline underline-offset-2">
        {gettext("Connect your AI to ask for one")}
      </.link>
    </p>
    """
  end

  @doc "What the analysis means for the person, instead of a reachability tag."
  attr :id, :string, default: nil
  attr :reach, :atom, required: true, values: [:reachable, :unreachable, :unknown]
  attr :class, :string, default: nil

  def impact(assigns) do
    ~H"""
    <div
      id={@id}
      class={[
        "min-w-0 basis-full rounded-xl px-3 py-2 text-sm",
        if(@reach == :reachable, do: "bg-v-crit/10", else: "bg-v-sunk"),
        @class
      ]}
    >
      <p class="font-semibold">{impact_title(@reach)}</p>
      <p class="text-v-muted">{impact_text(@reach)}</p>
    </div>
    """
  end

  defp impact_title(:reachable), do: gettext("Affects your application")
  defp impact_title(:unreachable), do: gettext("Does not affect current use")
  defp impact_title(:unknown), do: gettext("Impact not confirmed")

  defp impact_text(:reachable),
    do:
      gettext(
        "According to the analysis, the vulnerable code runs in your application. Update it."
      )

  defp impact_text(:unreachable),
    do:
      gettext(
        "According to the analysis, your application never runs the vulnerable code. Update when convenient."
      )

  defp impact_text(:unknown),
    do:
      gettext(
        "The analysis could not tell whether the vulnerable code runs. Treat it as if it does."
      )
end
