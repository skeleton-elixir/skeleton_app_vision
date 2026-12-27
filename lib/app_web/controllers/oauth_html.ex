defmodule AppWeb.OAuthHTML do
  @moduledoc "Tela de autorização de um cliente MCP."
  use AppWeb, :html

  def authorize(assigns) do
    ~H"""
    <main class="mx-auto max-w-[520px] px-6 py-16">
      <section class="v-card p-8">
        <div :if={@error} id="oauth-error">
          <h1 class="text-2xl font-semibold">Não foi possível conectar</h1>
          <p class="mt-3 text-v-muted">{@error}</p>
        </div>

        <.form :if={!@error} for={%{}} action={~p"/oauth/authorize"} method="post" id="oauth-consent">
          <h1 class="text-2xl font-semibold leading-tight">
            Autorizar “{@client.client_name}” a consultar o app-vision?
          </h1>
          <p class="mt-3 text-v-muted">
            Ele vai ver as dependências, versões e achados de segurança de <strong>todas</strong>
            as aplicações. O acesso volta para <code class="font-mono">{@destination}</code>.
            Se você não começou essa conexão agora, negue.
          </p>

          <input :for={{key, value} <- @params} type="hidden" name={key} value={value} />

          <label class="mt-5 flex items-start gap-3 text-sm">
            <input type="checkbox" name="write" value="true" checked class="mt-1" />
            <span>Permitir gravar soluções e achados, e descartá-los (desmarque para somente leitura)</span>
          </label>

          <div class="mt-6 flex gap-3">
            <button
              type="submit"
              name="decision"
              value="allow"
              class="rounded-full bg-v-ink px-5 py-2 text-v-paper"
            >
              Autorizar
            </button>
            <button
              type="submit"
              name="decision"
              value="deny"
              class="rounded-full border border-v-hair px-5 py-2"
            >
              Negar
            </button>
          </div>
        </.form>
      </section>
    </main>
    """
  end
end
