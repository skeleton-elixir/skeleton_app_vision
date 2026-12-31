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
        title: "Malformed multipart consumes memory",
        recommendation: "mix deps.update plug"
      },
      extra
    )
  end

  # Line colors are assembled by name in the code (var(--color-v-line-#{name})): Tailwind only
  # keeps them in the final CSS with `@theme static`. Without it, production keeps only the literal ones.
  test "the theme keeps every line color in the final CSS" do
    css = File.read!("assets/css/app.css")

    assert css =~ "@theme static"
    for name <- ~w(api billing web admin mobile), do: assert(css =~ "--color-v-line-#{name}:")
  end

  test "without any application, shows the step to create the first one", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#empty-state")
    assert has_element?(view, "#empty-go-tokens")
    refute has_element?(view, "#network-map")
  end

  test "a registered application that has not reported is not on the map", %{conn: conn} do
    {_project, _token} = project_fixture()
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#empty-state")
  end

  describe "with applications that reported" do
    setup do
      {api, _} = project_fixture(%{name: "acme-api"})
      {web, _} = project_fixture(%{name: "acme-web", stack: "react"})
      {:ok, _} = Inventory.record_snapshot(api, plug_payload("1.16.0"))
      {:ok, _} = Inventory.record_snapshot(web, plug_payload("1.16.0"))
      %{api: api, web: web}
    end

    test "each application becomes a line on the map", %{conn: conn, api: api, web: web} do
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#app-#{api.id}")
      assert has_element?(view, "#app-#{web.id}")
      assert has_element?(view, "#network-map")
      assert has_element?(view, "#fleet-overview")
      refute has_element?(view, "#empty-state")
    end

    test "long station names wrap instead of being cut", %{conn: conn, api: api} do
      components =
        for name <- ~w(argon2_elixir phoenix_live_dashboard),
            do: %{"ecosystem" => "hex", "name" => name, "version" => "1.0.0", "direct" => true}

      {:ok, _} = Inventory.record_snapshot(api, valid_payload(%{"components" => components}))
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#app-#{api.id} .v-lbl text", "argon2_elixir")
      assert has_element?(view, "#app-#{api.id} .v-lbl text", "phoenix_live_")
      assert has_element?(view, "#app-#{api.id} .v-lbl text", "dashboard")
    end

    test "two environments of one application stay distinguishable", %{conn: conn, api: api} do
      source = App.Repo.get!(App.Inventory.Source, api.source_id)
      {:ok, staging} = Inventory.ensure_project(source, "staging")
      {:ok, _} = Inventory.record_snapshot(staging, plug_payload("1.16.0"))

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#app-#{staging.id} text", "staging")
      assert has_element?(view, "#app-#{api.id} text", "production")
    end

    test "a line with only low findings says so", %{conn: conn, api: api} do
      {:ok, _} = Findings.submit(api, "claude", [finding(%{severity: "low"})])
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#line-#{api.id} text", "low")
    end

    test "an agent's finding shows up, and the propagated one is marked", %{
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

    test "opens the highest-risk line by default", %{conn: conn, api: api, web: web} do
      {:ok, _} = Findings.submit(web, "claude", [finding()])

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#app-detail", "acme-web")
      refute has_element?(view, "#cve-empty-api-#{api.id}")
    end

    test "shows the commit, linked when the repository is known", %{conn: conn, api: api} do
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

    test "without a repository, the commit shows without a link", %{conn: conn, api: api} do
      {:ok, _} =
        Inventory.record_snapshot(
          api,
          Map.put(plug_payload("1.16.0"), "git_sha", "0123456789abcdef")
        )

      {:ok, view, _html} = live(conn, ~p"/?app=#{api.id}")

      assert has_element?(view, "#git-sha", "0123456")
      refute has_element?(view, "#git-sha a")
    end

    test "selects a line on map click", %{conn: conn, api: api} do
      {:ok, view, _html} = live(conn, ~p"/")

      view |> element("#app-#{api.id}") |> render_click()

      assert_patch(view, ~p"/?app=#{api.id}")
      assert has_element?(view, "#app-detail", "acme-api")
    end

    test "a missing application parameter falls back to the highest risk", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/?app=does-not-exist")
      assert has_element?(view, "#app-detail")
    end

    test "the footer shows no ingestion address, and says when there is no AI access", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, ~p"/")

      refute has_element?(view, "#ingest-panel")
      refute render(view) =~ "/api/ingest"
      assert has_element?(view, "#agents-none")
      assert has_element?(view, "#mcp-endpoint")
    end

    test "only registered, non-revoked AI agents are shown", %{conn: conn} do
      {:ok, _token, _} = App.Agents.create_token(%{name: "Claude Code"})

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#agents-panel", "Claude Code")
    end
  end
end
