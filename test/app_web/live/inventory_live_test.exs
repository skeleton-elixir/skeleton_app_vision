defmodule AppWeb.InventoryLiveTest do
  use AppWeb.ConnCase

  import App.InventoryFixtures
  import Phoenix.LiveViewTest

  alias App.{Findings, Inventory}

  defp plug_payload(version) do
    valid_payload(%{
      "components" => [
        %{"ecosystem" => "hex", "name" => "phoenix", "version" => "1.7.14", "direct" => true},
        %{
          "ecosystem" => "hex",
          "name" => "plug",
          "version" => version,
          "direct" => false,
          "via" => ["phoenix"]
        }
      ]
    })
  end

  defp finding(extra \\ %{}) do
    Map.merge(
      %{
        advisory_id: "CVE-2026-21044",
        package: "plug",
        ecosystem: "hex",
        installed_version: "1.16.0",
        fixed_in: "1.16.2",
        severity: "high",
        title: "Multipart malformado consome memória",
        recommendation: "mix deps.update plug"
      },
      extra
    )
  end

  # As cores das linhas são montadas pelo nome no código (var(--color-v-line-#{nome})): o Tailwind só as
  # mantém no CSS final com `@theme static`. Sem isso, em produção sobram só as usadas por extenso.
  test "o tema mantém todas as cores de linha no CSS final" do
    css = File.read!("assets/css/app.css")

    assert css =~ "@theme static"
    for name <- ~w(api billing web admin mobile), do: assert(css =~ "--color-v-line-#{name}:")
  end

  test "sem nenhuma aplicação, mostra o passo para criar a primeira", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#empty-state")
    assert has_element?(view, "#empty-go-tokens")
    refute has_element?(view, "#network-map")
  end

  test "aplicação cadastrada que ainda não reportou não aparece no mapa", %{conn: conn} do
    {_project, _token} = project_fixture()
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#empty-state")
  end

  describe "com aplicações que reportaram" do
    setup do
      {api, _} = project_fixture(%{name: "acme-api"})
      {web, _} = project_fixture(%{name: "acme-web", stack: "react"})
      {:ok, _} = Inventory.record_snapshot(api, plug_payload("1.16.0"))
      {:ok, _} = Inventory.record_snapshot(web, plug_payload("1.16.0"))
      %{api: api, web: web}
    end

    test "cada aplicação vira uma linha do mapa", %{conn: conn, api: api, web: web} do
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#app-#{api.id}")
      assert has_element?(view, "#app-#{web.id}")
      assert has_element?(view, "#network-map")
      assert has_element?(view, "#fleet-overview")
      refute has_element?(view, "#empty-state")
    end

    test "o achado de um agente aparece, e o propagado vem marcado", %{
      conn: conn,
      api: api,
      web: web
    } do
      {:ok, _} = Findings.submit(api, "claude", [finding()])
      [propagated] = Findings.list(web, "open")

      {:ok, view, _html} = live(conn, ~p"/?app=#{web.id}")

      assert has_element?(view, "#cve-#{propagated.id}")
      assert has_element?(view, "#cve-#{propagated.id}-propagated", "acme-api")
      assert has_element?(view, "#dep-#{web.id}-plug")

      {:ok, view, _html} = live(conn, ~p"/?app=#{api.id}")
      [own] = Findings.list(api, "open")
      assert has_element?(view, "#cve-#{own.id}")
      refute has_element?(view, "#cve-#{own.id}-propagated")
    end

    test "abre por padrão a linha de maior risco", %{conn: conn, api: api, web: web} do
      {:ok, _} = Findings.submit(web, "claude", [finding()])

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#app-detail", "acme-web")
      refute has_element?(view, "#cve-empty-api-#{api.id}")
    end

    test "mostra o commit, com link quando o repositório é conhecido", %{conn: conn, api: api} do
      source = App.Repo.get!(App.Inventory.Source, api.source_id)

      {:ok, _} =
        Inventory.update_source_repository(source, "https://github.com/skeleton-elixir/acme-api")

      {:ok, _} =
        Inventory.record_snapshot(
          api,
          Map.put(plug_payload("1.16.0"), "git_sha", "0123456789abcdef")
        )

      {:ok, view, _html} = live(conn, ~p"/?app=#{api.id}")

      assert has_element?(
               view,
               "#git-sha a[href='https://github.com/skeleton-elixir/acme-api/commit/0123456789abcdef']",
               "0123456"
             )
    end

    test "sem repositório, o commit aparece sem link", %{conn: conn, api: api} do
      {:ok, _} =
        Inventory.record_snapshot(
          api,
          Map.put(plug_payload("1.16.0"), "git_sha", "0123456789abcdef")
        )

      {:ok, view, _html} = live(conn, ~p"/?app=#{api.id}")

      assert has_element?(view, "#git-sha", "0123456")
      refute has_element?(view, "#git-sha a")
    end

    test "seleciona uma linha ao clicar no mapa", %{conn: conn, api: api} do
      {:ok, view, _html} = live(conn, ~p"/")

      view |> element("#app-#{api.id}") |> render_click()

      assert_patch(view, ~p"/?app=#{api.id}")
      assert has_element?(view, "#app-detail", "acme-api")
    end

    test "parâmetro de aplicação inexistente cai na de maior risco", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/?app=nao-existe")
      assert has_element?(view, "#app-detail")
    end

    test "o rodapé não mostra endereço de ingestão, e avisa quando não há acesso de IA", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, ~p"/")

      refute has_element?(view, "#ingest-panel")
      refute render(view) =~ "/api/ingest"
      assert has_element?(view, "#agents-none")
      assert has_element?(view, "#mcp-endpoint")
    end

    test "só aparecem agentes de IA cadastrados e não revogados", %{conn: conn} do
      {:ok, _token, _} = App.Agents.create_token(%{name: "Claude Code"})

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#agents-panel", "Claude Code")
    end
  end
end
