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

  describe "aplicações" do
    test "abre com os formulários e o menu", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      assert has_element?(view, "select#source_stack.v-select")

      assert has_element?(view, "#source-form")
      assert has_element?(view, "#agent-form")
      assert has_element?(view, "#nav-tokens[aria-current=page]")
      assert has_element?(view, "#sources-empty")
    end

    test "cria a aplicação só com o nome e mostra o token uma vez", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "acme-api")

      assert has_element?(view, "#revealed-token")
      token = revealed_token(view)
      assert String.starts_with?(token, "avt_")

      # o token funciona de verdade
      assert %{name: "acme-api"} = Inventory.get_source_by_token(token)
      assert has_element?(view, "#sources li", "acme-api")

      # sem ambiente: ele nasce quando a lib reportar
      assert render(view) =~ "Nenhum ambiente reportou ainda"
    end

    test "traz os comandos prontos com o token", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "acme-api")
      token = revealed_token(view)
      html = render(view)

      assert html =~ "SKELETON_APP_VISION_TOKEN=" <> token
      assert html =~ "sparse: &quot;libs/elixir&quot;"
      assert html =~ "otp_app"
    end

    test "aplicação React/React Native mostra os comandos da lib JS, não os do Elixir", %{
      conn: conn
    } do
      for stack <- ["react", "react_native"] do
        {:ok, view, _html} = live(conn, ~p"/tokens")
        create_source(view, "app-#{stack}", stack)
        html = render(view)

        assert html =~ "skeleton-app-vision-report"
        assert html =~ "pnpm exec"
        assert html =~ "libs/js"
        assert html =~ "nunca no código do app"
        refute html =~ "otp_app"
      end
    end

    test "o token some ao dispensar e não volta ao reabrir a página", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "acme-api")
      token = revealed_token(view)

      view |> element("#dismiss-token") |> render_click()
      refute has_element?(view, "#revealed-token")
      refute render(view) =~ token

      {:ok, again, html} = live(conn, ~p"/tokens")
      refute has_element?(again, "#revealed-token")
      refute html =~ token
      # mas a aplicação continua na lista, só com o prefixo
      assert html =~ "acme-api"
      assert html =~ String.slice(token, 0, 8)
    end

    test "nome repetido e nome vazio dão erro na tela, sem criar", %{conn: conn} do
      {:ok, _, _} = Inventory.create_source(%{name: "acme-api", stack: "elixir"})
      {:ok, view, _html} = live(conn, ~p"/tokens")

      html = create_source(view, "acme-api")
      assert html =~ "já existe uma aplicação com esse nome"
      refute has_element?(view, "#revealed-token")

      assert view |> form("#source-form", source: %{name: "", stack: "elixir"}) |> render_change() =~
               "obrigatório"

      assert length(Inventory.list_sources()) == 1
    end

    test "o ambiente que a lib reporta aparece sob a aplicação", %{conn: conn} do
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
      refute html =~ "Nenhum ambiente reportou ainda"
    end

    test "ambiente de desenvolvimento nasce silenciado; produção, com avisos", %{conn: conn} do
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

    test "o interruptor liga e desliga os avisos do ambiente", %{conn: conn} do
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

    test "renovar o token invalida o antigo e mostra o novo", %{conn: conn} do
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
      assert render(view) =~ "O token antigo já parou de valer"
    end

    test "excluir remove a aplicação e o que ela reportou", %{conn: conn} do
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

  describe "repositório da aplicação" do
    test "cadastra o link junto com a aplicação e mostra como link", %{conn: conn} do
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

    test "o repositório é opcional", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      create_source(view, "sem-repo")

      assert Inventory.list_sources() |> hd() |> Map.fetch!(:repository_url) == nil
      refute has_element?(view, "#sources a[href^=http]")
      assert render(view) =~ "adicionar repositório"
    end

    test "link com usuário/senha ou token é recusado e a aplicação não é criada", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      html =
        view
        |> form("#source-form",
          source: %{
            name: "acme-api",
            stack: "elixir",
            repository_url: "https://ghp_segredo@github.com/skeleton-elixir/acme-api"
          }
        )
        |> render_submit()

      assert html =~ "sem usuário e senha"
      refute html =~ "ghp_segredo\"", "o segredo digitado não pode voltar renderizado como link"
      assert Inventory.list_sources() == []
    end

    test "esquema perigoso (javascript:) é recusado e nunca vira href", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      view
      |> form("#source-form",
        source: %{name: "x", stack: "elixir", repository_url: "javascript:alert(1)"}
      )
      |> render_submit()

      assert Inventory.list_sources() == []
      refute render(view) =~ ~s(href="javascript:)
    end

    test "edita, e limpa, o repositório de uma aplicação que já existe", %{conn: conn} do
      {:ok, source, _} = Inventory.create_source(%{name: "acme-api", stack: "elixir"})
      {:ok, view, _html} = live(conn, ~p"/tokens")

      view
      |> form("#repo-form-#{source.id}",
        repository_url: "https://github.com/skeleton-elixir/acme-api"
      )
      |> render_submit()

      assert Inventory.get_source!(source.id).repository_url ==
               "https://github.com/skeleton-elixir/acme-api"

      assert render(view) =~ "Repositório salvo"
      assert render(view) =~ "editar repositório"

      view |> form("#repo-form-#{source.id}", repository_url: "") |> render_submit()
      assert Inventory.get_source!(source.id).repository_url == nil
      assert render(view) =~ "adicionar repositório"
    end

    test "edição inválida avisa e não muda o que estava salvo", %{conn: conn} do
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

      assert html =~ "Repositório inválido"

      assert Inventory.get_source!(source.id).repository_url ==
               "https://github.com/skeleton-elixir/acme-api"
    end

    test "o texto explica que é só o link", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/tokens")
      assert html =~ "Nenhuma senha ou token do GitHub é guardado"
    end
  end

  describe "acesso de IA (MCP)" do
    test "cria o acesso e mostra o comando do Claude com o token", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      view |> form("#agent-form", agent_token: %{name: "Claude do time"}) |> render_submit()

      token = revealed_token(view)
      assert String.starts_with?(token, "avm_")
      assert Agents.authenticate(token)
      assert render(view) =~ "claude mcp add --transport http skeleton-app-vision"
      assert has_element?(view, "#agents li", "Claude do time")
    end

    test "padrão é leitura e gravação; dá para criar um acesso somente leitura", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      view |> form("#agent-form", agent_token: %{name: "Painel"}) |> render_submit()
      assert Agents.authenticate(revealed_token(view)).scope == "write"

      view
      |> form("#agent-form", agent_token: %{name: "Só consulta", scope: "read"})
      |> render_submit()

      read_only = Agents.authenticate(revealed_token(view))
      assert read_only.scope == "read"
      assert has_element?(view, "#agent-scope-#{read_only.id}", "somente leitura")
    end

    test "revogar tira o acesso na hora", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")
      view |> form("#agent-form", agent_token: %{name: "Claude"}) |> render_submit()
      token = revealed_token(view)
      agent = Agents.list_tokens() |> hd()

      view |> element("#revoke-#{agent.id}") |> render_click()

      assert Agents.authenticate(token) == nil
      assert has_element?(view, "#agents li", "revogado")
      refute has_element?(view, "#revoke-#{agent.id}")
    end

    test "renovar o token de uma IA invalida o antigo e mostra o novo", %{conn: conn} do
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
      assert render(view) =~ "O token antigo já parou de valer"
    end

    test "acesso revogado não pode ser renovado", %{conn: conn} do
      {:ok, agent, _token} = Agents.create_token(%{name: "Claude"})
      {:ok, revoked} = Agents.revoke(agent)

      assert_raise FunctionClauseError, fn -> Agents.rotate_token(revoked) end

      {:ok, view, _html} = live(conn, ~p"/tokens")
      refute has_element?(view, "#rotate-agent-#{agent.id}")
    end

    test "mostra exemplos de configuração de MCP, com marcador no lugar do token", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/tokens")

      assert has_element?(view, "#mcp-examples")
      assert html =~ "claude mcp add --transport http skeleton-app-vision"
      assert html =~ "mcp-remote"
      assert html =~ "SEU_TOKEN"
      assert html =~ "só aparece"
    end

    test "os exemplos de JSON são válidos e apontam para o /mcp com o token" do
      snippets = AppWeb.TokensLive.mcp_snippets("avm_exemplo")

      {_, json} = Enum.find(snippets, fn {label, _} -> label =~ "Cursor" end)

      assert %{"mcpServers" => %{"skeleton-app-vision" => %{"url" => url, "headers" => headers}}} =
               Jason.decode!(json)

      assert String.ends_with?(url, "/mcp")
      assert headers == %{"Authorization" => "Bearer avm_exemplo"}

      {_, desktop} = Enum.find(snippets, fn {label, _} -> label =~ "Desktop" end)

      assert %{"mcpServers" => %{"skeleton-app-vision" => %{"command" => "npx", "args" => args}}} =
               Jason.decode!(desktop)

      assert "mcp-remote" in args and "Authorization: Bearer avm_exemplo" in args
    end

    test "nome vazio não cria", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/tokens")

      assert view |> form("#agent-form", agent_token: %{name: ""}) |> render_submit() =~
               "obrigatório"

      assert Agents.list_tokens() == []
    end
  end

  test "a página exige o login do painel", %{conn: conn} do
    Application.put_env(:app, :panel_auth, username: "admin", password: "segredo")
    on_exit(fn -> Application.delete_env(:app, :panel_auth) end)

    assert conn |> get(~p"/tokens") |> redirected_to() == "/login"

    authed = post(conn, ~p"/login", %{"username" => "admin", "password" => "segredo"})
    assert redirected_to(authed) == "/"
    assert authed |> get(~p"/tokens") |> html_response(200) =~ "Tokens de acesso"
  end
end
