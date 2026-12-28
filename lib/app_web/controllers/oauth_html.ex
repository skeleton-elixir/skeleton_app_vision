defmodule AppWeb.OAuthHTML do
  @moduledoc "Authorization screen for an MCP client."
  use AppWeb, :html

  def authorize(assigns) do
    ~H"""
    <main class="mx-auto max-w-[520px] px-6 py-16">
      <section class="v-card p-8">
        <div :if={@error} id="oauth-error">
          <h1 class="text-2xl font-semibold">{gettext("Could not connect")}</h1>
          <p class="mt-3 text-v-muted">{@error}</p>
        </div>

        <.form :if={!@error} for={%{}} action={~p"/oauth/authorize"} method="post" id="oauth-consent">
          <h1 class="text-2xl font-semibold leading-tight">
            {gettext("Authorize “%{client}” to query app-vision?", client: @client.client_name)}
          </h1>
          <p class="mt-3 text-v-muted">
            {gettext("It will see the dependencies, versions and security findings of")}
            <strong>{gettext("all")}</strong>
            {gettext("applications. Access is sent back to")} <code class="font-mono">{@destination}</code>. {gettext(
              "If you did not just start this connection, deny it."
            )}
          </p>

          <input :for={{key, value} <- @params} type="hidden" name={key} value={value} />

          <label class="mt-5 flex items-start gap-3 text-sm">
            <input type="checkbox" name="write" value="true" checked class="mt-1" />
            <span>{gettext(
              "Allow recording solutions and findings, and dismissing them (uncheck for read only)"
            )}</span>
          </label>

          <div class="mt-6 flex gap-3">
            <button
              type="submit"
              name="decision"
              value="allow"
              class="rounded-full bg-v-ink px-5 py-2 text-v-paper"
            >
              {gettext("Authorize")}
            </button>
            <button
              type="submit"
              name="decision"
              value="deny"
              class="rounded-full border border-v-hair px-5 py-2"
            >
              {gettext("Deny")}
            </button>
          </div>
        </.form>
      </section>
    </main>
    """
  end
end
