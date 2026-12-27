defmodule AppWeb.SessionHTML do
  @moduledoc "Panel login page. A plain HTML form, so password managers can fill it."
  use AppWeb, :html

  def new(assigns) do
    ~H"""
    <main class="mx-auto max-w-[420px] px-6 py-16">
      <section class="v-card p-8">
        <h1 class="text-2xl font-semibold">skeleton-app-vision</h1>

        <p :if={@error} id="login-error" role="alert" class="mt-3 text-sm text-error">{@error}</p>

        <.form for={%{}} action={~p"/login"} method="post" id="login-form" class="mt-6 space-y-4">
          <label class="block text-sm">
            <span>{gettext("User")}</span>
            <input
              type="text"
              name="username"
              id="username"
              value={@username}
              autocomplete="username"
              autocapitalize="none"
              required
              autofocus
              class="mt-1 w-full rounded-xl border border-v-hair bg-v-paper px-3 py-2"
            />
          </label>
          <label class="block text-sm">
            <span>{gettext("Password")}</span>
            <input
              type="password"
              name="password"
              id="password"
              autocomplete="current-password"
              required
              class="mt-1 w-full rounded-xl border border-v-hair bg-v-paper px-3 py-2"
            />
          </label>
          <button type="submit" class="w-full rounded-full bg-v-ink px-5 py-2 text-v-paper">
            {gettext("Sign in")}
          </button>
        </.form>
      </section>
    </main>
    """
  end
end
