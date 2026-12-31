defmodule AppWeb.TokensLiveTest do
  use AppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import App.InventoryFixtures

  alias App.{Agents, Inventory}

  defp create_source(view, name, stack \\ "elixir") do
    view
    |> form("#source-form", source: %{name: name, stack: stack})
    |> render_submit()
  end

  defp revealed_token(view),
    do:
      view
      |> element("#revealed-token-value")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> String.trim()

  describe "applications" do
    test "opens with the forms and the menu", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      assert has_element?(view, "select#source_stack.v-select")

      assert has_element?(view, "#source-form")
      assert has_element?(view, "#agent-form")
      assert has_element?(view, "#nav-tokens[aria-current=page]")
      assert has_element?(view, "#sources-empty")
    end

    test "creates the application with just the name and shows the token once", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "acme-api")

      assert has_element?(view, "#revealed-token")
      token = revealed_token(view)
      assert String.starts_with?(token, "avt_")

      # the token really works
      assert %{name: "acme-api"} = Inventory.get_source_by_token(token)
      assert has_element?(view, "#sources li", "acme-api")

      # no environment: it is created when the lib reports
      assert render(view) =~ "No environment has reported yet"
    end

    test "gives ready-made commands with the token", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "acme-api")
      token = revealed_token(view)
      html = render(view)

      assert html =~ "SKELETON_APP_VISION_TOKEN=" <> token
      assert html =~ "{:skeleton_app_vision, &quot;~&gt; 0.1&quot;}"
      assert html =~ "otp_app"
    end

    test "a React/React Native application shows the JS lib commands, not the Elixir ones", %{
      conn: conn
    } do
      for stack <- ["react", "react_native"] do
        {:ok, view, _html} = live(conn, ~p"/tokens")
        create_source(view, "app-#{stack}", stack)
        html = render(view)

        assert html =~ "skeleton-app-vision-report"
        assert html =~ "pnpm exec"
        assert html =~ "pnpm add -D skeleton-app-vision-report"
        assert html =~ "never in the app code"
        refute html =~ "otp_app"
      end
    end

    test "the token disappears when dismissed and does not come back when the page is reopened",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "acme-api")
      token = revealed_token(view)

      view |> element("#dismiss-token") |> render_click()
      refute has_element?(view, "#revealed-token")
      refute render(view) =~ token

      {:ok, again, html} = live(conn, ~p"/tokens")
      refute has_element?(again, "#revealed-token")
      refute html =~ token
      # but the application stays in the list, with the prefix only
      assert html =~ "acme-api"
      assert html =~ String.slice(token, 0, 8)
    end

    test "a repeated name and an empty name show an error on screen, without creating", %{
      conn: conn
    } do
      {:ok, _, _} = Inventory.create_source(%{name: "acme-api", stack: "elixir"})
      {:ok, view, _html} = live(conn, ~p"/tokens")

      html = create_source(view, "acme-api")
      assert html =~ "an application with this name already exists"
      refute has_element?(view, "#revealed-token")

      assert view |> form("#source-form", source: %{name: "", stack: "elixir"}) |> render_change() =~
               "is required"

      assert length(Inventory.list_sources()) == 1
    end

    test "the environment the lib reports appears under the application", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "acme-api")
      token = revealed_token(view)
      source = Inventory.get_source_by_token(token)

      for env <- ~w(dev production) do
        {:ok, _project, _} = Inventory.ingest(source, valid_payload(%{"environment" => env}))
      end

      {:ok, _view, html} = live(conn, ~p"/tokens")
      assert html =~ "dev"
      assert html =~ "production"
      refute html =~ "No environment has reported yet"
    end

    test "a development environment starts muted; production, with alerts", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "acme-api")
      source = view |> revealed_token() |> Inventory.get_source_by_token()

      envs =
        for env <- ~w(dev local production staging), into: %{} do
          {:ok, project, _} = Inventory.ingest(source, valid_payload(%{"environment" => env}))
          {env, project}
        end

      assert envs["dev"].id |> Inventory.get_project!() |> Map.fetch!(:notify) == false
      assert envs["local"].id |> Inventory.get_project!() |> Map.fetch!(:notify) == false
      assert envs["production"].id |> Inventory.get_project!() |> Map.fetch!(:notify) == true
      assert envs["staging"].id |> Inventory.get_project!() |> Map.fetch!(:notify) == true
    end

    test "the switch turns the environment's alerts on and off", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "acme-api")
      source = view |> revealed_token() |> Inventory.get_source_by_token()

      {:ok, project, _} =
        Inventory.ingest(source, valid_payload(%{"environment" => "production"}))

      {:ok, view, _html} = live(conn, ~p"/tokens")
      assert has_element?(view, "#notify-#{project.id}[aria-pressed=true]")

      view |> element("#notify-#{project.id}") |> render_click()
      assert has_element?(view, "#notify-#{project.id}[aria-pressed=false]")
      refute Inventory.get_project!(project.id).notify

      view |> element("#notify-#{project.id}") |> render_click()
      assert has_element?(view, "#notify-#{project.id}[aria-pressed=true]")
      assert Inventory.get_project!(project.id).notify
    end

    test "rotating the token invalidates the old one and shows the new one", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "acme-api")
      old = revealed_token(view)
      source = Inventory.get_source_by_token(old)
      view |> element("#dismiss-token") |> render_click()

      view |> element("#rotate-#{source.id}") |> render_click()
      new = revealed_token(view)

      assert new != old
      assert Inventory.get_source_by_token(old) == nil
      assert %{name: "acme-api"} = Inventory.get_source_by_token(new)
      assert render(view) =~ "The old token no longer works"
    end

    test "deleting removes the application and what it reported", %{conn: conn} do
      {project, _token} = project_fixture(%{name: "acme-api"})
      {:ok, _} = Inventory.record_snapshot(project, valid_payload())
      source = App.Repo.get!(App.Inventory.Source, project.source_id)

      {:ok, view, _html} = live(conn, ~p"/tokens")
      view |> element("#delete-#{source.id}") |> render_click()

      refute has_element?(view, "#sources li", "acme-api")
      assert Inventory.list_sources() == []
      assert App.Repo.aggregate(App.Inventory.Snapshot, :count) == 0
    end
  end

  describe "application repository" do
    test "saves the link with the application and shows it as a link", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      view
      |> form("#source-form",
        source: %{
          name: "acme-api",
          stack: "elixir",
          repository_url: "git@github.com:skeleton-elixir/acme-api.git"
        }
      )
      |> render_submit()

      source = Inventory.list_sources() |> hd()
      assert source.repository_url == "git@github.com:skeleton-elixir/acme-api.git"

      assert has_element?(
               view,
               ~s(a[href="https://github.com/skeleton-elixir/acme-api"][target=_blank][rel~=noopener]),
               "github.com/skeleton-elixir/acme-api"
             )
    end

    test "the repository is optional", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "no-repo")

      assert Inventory.list_sources() |> hd() |> Map.fetch!(:repository_url) == nil
      refute has_element?(view, "#sources a[href^=http]")
      assert render(view) =~ "add repository"
    end

    test "a link with user/password or token is rejected and the application is not created", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      html =
        view
        |> form("#source-form",
          source: %{
            name: "acme-api",
            stack: "elixir",
            repository_url: "https://ghp_secret@github.com/skeleton-elixir/acme-api"
          }
        )
        |> render_submit()

      assert html =~ "no username or password"
      refute html =~ "ghp_secret\"", "the typed secret must not be rendered back as a link"
      assert Inventory.list_sources() == []
    end

    test "a dangerous scheme (javascript:) is rejected and never becomes an href", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      view
      |> form("#source-form",
        source: %{name: "x", stack: "elixir", repository_url: "javascript:alert(1)"}
      )
      |> render_submit()

      assert Inventory.list_sources() == []
      refute render(view) =~ ~s(href="javascript:)
    end

    test "edits, and clears, the repository of an existing application", %{conn: conn} do
      {:ok, source, _} = Inventory.create_source(%{name: "acme-api", stack: "elixir"})
      {:ok, view, _html} = live(conn, ~p"/tokens")

      view
      |> form("#repo-form-#{source.id}",
        repository_url: "https://github.com/skeleton-elixir/acme-api"
      )
      |> render_submit()

      assert Inventory.get_source!(source.id).repository_url ==
               "https://github.com/skeleton-elixir/acme-api"

      assert render(view) =~ "Repository saved"
      assert render(view) =~ "edit repository"

      view |> form("#repo-form-#{source.id}", repository_url: "") |> render_submit()
      assert Inventory.get_source!(source.id).repository_url == nil
      assert render(view) =~ "add repository"
    end

    test "an invalid edit warns and does not change what was saved", %{conn: conn} do
      {:ok, source, _} =
        Inventory.create_source(%{
          name: "acme-api",
          stack: "elixir",
          repository_url: "https://github.com/skeleton-elixir/acme-api"
        })

      {:ok, view, _html} = live(conn, ~p"/tokens")

      html =
        view
        |> form("#repo-form-#{source.id}", repository_url: "https://token@github.com/a/b")
        |> render_submit()

      assert html =~ "Invalid repository"

      assert Inventory.get_source!(source.id).repository_url ==
               "https://github.com/skeleton-elixir/acme-api"
    end

    test "the text explains it is only the link", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/tokens")
      assert html =~ "No GitHub password or token is stored"
    end
  end

  describe "AI access (MCP)" do
    test "creates the access and shows the Claude command with the token", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      view |> form("#agent-form", agent_token: %{name: "Team Claude"}) |> render_submit()

      token = revealed_token(view)
      assert String.starts_with?(token, "avm_")
      assert Agents.authenticate(token)
      assert render(view) =~ "claude mcp add --transport http skeleton-app-vision"
      assert has_element?(view, "#agents li", "Team Claude")
    end

    test "the default is read and write; a read-only access can be created", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      view |> form("#agent-form", agent_token: %{name: "Panel"}) |> render_submit()
      assert Agents.authenticate(revealed_token(view)).scope == "write"

      view
      |> form("#agent-form", agent_token: %{name: "Query only", scope: "read"})
      |> render_submit()

      read_only = Agents.authenticate(revealed_token(view))
      assert read_only.scope == "read"
      assert has_element?(view, "#agent-scope-#{read_only.id}", "read only")
    end

    test "revoking removes access immediately", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      view |> form("#agent-form", agent_token: %{name: "Claude"}) |> render_submit()
      token = revealed_token(view)
      agent = Agents.list_tokens() |> hd()

      view |> element("#revoke-#{agent.id}") |> render_click()

      assert Agents.authenticate(token) == nil
      assert has_element?(view, "#agents li", "revoked")
      refute has_element?(view, "#revoke-#{agent.id}")
    end

    test "rotating an AI's token invalidates the old one and shows the new one", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      view |> form("#agent-form", agent_token: %{name: "Claude"}) |> render_submit()
      old = revealed_token(view)
      agent = Agents.list_tokens() |> hd()
      view |> element("#dismiss-token") |> render_click()

      view |> element("#rotate-agent-#{agent.id}") |> render_click()
      new = revealed_token(view)

      assert String.starts_with?(new, "avm_") and new != old
      assert Agents.authenticate(old) == nil
      assert Agents.authenticate(new)
      assert render(view) =~ "The old token no longer works"
    end

    test "a revoked access cannot be rotated", %{conn: conn} do
      {:ok, agent, _token} = Agents.create_token(%{name: "Claude"})
      {:ok, revoked} = Agents.revoke(agent)

      assert_raise FunctionClauseError, fn -> Agents.rotate_token(revoked) end

      {:ok, view, _html} = live(conn, ~p"/tokens")
      refute has_element?(view, "#rotate-agent-#{agent.id}")
    end

    test "shows MCP configuration examples, with a placeholder for the token", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/tokens")

      assert has_element?(view, "#mcp-examples")
      assert html =~ "claude mcp add --transport http skeleton-app-vision"
      assert html =~ "mcp-remote"
      assert html =~ "YOUR_TOKEN"
      assert html =~ "only shown"
    end

    test "the JSON examples are valid and point to /mcp with the token" do
      snippets = AppWeb.TokensLive.mcp_snippets("avm_example")

      {_, json} = Enum.find(snippets, fn {label, _} -> label =~ "Cursor" end)

      assert %{"mcpServers" => %{"skeleton-app-vision" => %{"url" => url, "headers" => headers}}} =
               Jason.decode!(json)

      assert String.ends_with?(url, "/mcp")
      assert headers == %{"Authorization" => "Bearer avm_example"}

      {_, desktop} = Enum.find(snippets, fn {label, _} -> label =~ "Desktop" end)

      assert %{"mcpServers" => %{"skeleton-app-vision" => %{"command" => "npx", "args" => args}}} =
               Jason.decode!(desktop)

      assert "mcp-remote" in args and "Authorization: Bearer avm_example" in args
    end

    test "an empty name does not create", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      assert view |> form("#agent-form", agent_token: %{name: ""}) |> render_submit() =~
               "is required"

      assert Agents.list_tokens() == []
    end
  end

  test "the page requires the panel login", %{conn: conn} do
    Application.put_env(:app, :panel_auth, username: "admin", password: "secret")
    on_exit(fn -> Application.delete_env(:app, :panel_auth) end)

    assert conn |> get(~p"/tokens") |> redirected_to() == "/login"

    authed = post(conn, ~p"/login", %{"username" => "admin", "password" => "secret"})
    assert redirected_to(authed) == "/"
    assert authed |> get(~p"/tokens") |> html_response(200) =~ "Access tokens"
  end
end
