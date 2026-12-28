defmodule AppWeb.LocaleTest do
  use AppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  # What `APP_LOCALE=pt_BR` sets in config/runtime.exs.
  defp portuguese do
    Application.put_env(:gettext, :default_locale, "pt_BR")
    on_exit(fn -> Application.put_env(:gettext, :default_locale, "en") end)
  end

  test "the panel is in English by default", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/tokens")

    assert html =~ ~s(lang="en")
    assert html =~ "Access tokens"
  end

  test "pt_BR translates the panel, the form errors and the fill_report language", %{conn: conn} do
    portuguese()
    {:ok, view, html} = live(conn, ~p"/tokens")

    assert html =~ ~s(lang="pt-BR")
    assert html =~ "Tokens de acesso"

    assert view |> form("#source-form", source: %{name: "", stack: "elixir"}) |> render_change() =~
             "obrigatório"

    {:reply, response, _} = App.Mcp.Prompts.FillReport.get_messages(%{}, %{})
    assert inspect(response) =~ "Brazilian Portuguese"
  end
end
