defmodule App.Mcp.ToolsTest do
  use App.DataCase, async: true

  import App.InventoryFixtures

  alias Anubis.Server.Frame
  alias App.Inventory
  alias App.Mcp.Tools

  defp decode(%{content: [%{"text" => text}]}), do: Jason.decode!(text)

  setup do
    {api, _} = project_fixture(%{name: "acme-api", stack: "elixir"})
    {web, _} = project_fixture(%{name: "acme-web", stack: "react"})

    {:ok, _} = Inventory.record_snapshot(api, valid_payload())

    {:ok, _} =
      Inventory.record_snapshot(
        web,
        valid_payload(%{
          "components" => [
            %{"ecosystem" => "npm", "name" => "axios", "version" => "1.7.2"},
            %{
              "ecosystem" => "npm",
              "name" => "plug",
              "version" => "9.9.9",
              "direct" => false,
              "via" => ["x", "y"]
            }
          ]
        })
      )

    %{frame: %Frame{}}
  end

  test "list_applications devolve as duas apps com contagem", %{frame: frame} do
    assert {:reply, %{isError: false} = response, _} = Tools.ListApplications.execute(%{}, frame)
    %{"applications" => apps} = decode(response)

    assert Enum.map(apps, & &1["name"]) == ["acme-api", "acme-web"]
    assert Enum.find(apps, &(&1["name"] == "acme-api"))["components"] == 3
    assert Enum.all?(apps, & &1["has_inventory"])
  end

  test "get_application traz SO e runtime", %{frame: frame} do
    {:reply, response, _} = Tools.GetApplication.execute(%{application: "acme-api"}, frame)
    data = decode(response)

    assert data["inventory"]["os"]["name"] == "Debian GNU/Linux 12"
    assert [%{"name" => "Elixir"} | _] = data["inventory"]["runtime"]
  end

  test "aplicação inexistente vira erro de tool com dica", %{frame: frame} do
    assert {:reply, %{isError: true} = response, _} =
             Tools.GetApplication.execute(%{application: "nao-existe"}, frame)

    assert [%{"text" => text}] = response.content
    assert text =~ "list_applications"
  end

  test "mesmo nome em dois ambientes exige environment", %{frame: frame} do
    [api] = Inventory.find_projects("acme-api")
    environment_fixture(api, "staging")

    assert {:reply, %{isError: true} = response, _} =
             Tools.GetApplication.execute(%{application: "acme-api"}, frame)

    assert [%{"text" => text}] = response.content
    assert text =~ "environment"

    assert {:reply, %{isError: false}, _} =
             Tools.GetApplication.execute(
               %{application: "acme-api", environment: "production"},
               frame
             )
  end

  test "list_components filtra por escopo e por nome", %{frame: frame} do
    {:reply, all, _} = Tools.ListComponents.execute(%{application: "acme-api"}, frame)
    assert decode(all)["total"] == 3

    {:reply, transitive, _} =
      Tools.ListComponents.execute(%{application: "acme-api", scope: "transitive"}, frame)

    assert Enum.map(decode(transitive)["components"], & &1["name"]) == ["openssl", "plug"]

    {:reply, query, _} =
      Tools.ListComponents.execute(%{application: "acme-api", query: "PHOE"}, frame)

    assert [%{"name" => "phoenix"}] = decode(query)["components"]
  end

  test "busca por nome trata % e _ como texto, não como curinga", %{frame: frame} do
    {:reply, response, _} =
      Tools.ListComponents.execute(%{application: "acme-api", query: "%"}, frame)

    assert decode(response)["total"] == 0
  end

  test "get_dependency_path mostra quem trouxe o pacote", %{frame: frame} do
    {:reply, response, _} =
      Tools.GetDependencyPath.execute(%{application: "acme-web", package: "plug"}, frame)

    assert [%{"direct" => false, "path" => ["x", "y", "plug"]}] = decode(response)["occurrences"]
  end

  test "get_dependency_path de pacote ausente é erro", %{frame: frame} do
    assert {:reply, %{isError: true}, _} =
             Tools.GetDependencyPath.execute(%{application: "acme-web", package: "nada"}, frame)
  end

  test "find_package acha o pacote nas apps certas", %{frame: frame} do
    {:reply, response, _} = Tools.FindPackage.execute(%{package: "plug"}, frame)
    data = decode(response)
    assert data["count"] == 2

    assert Enum.map(data["found_in"], &{&1["application"], &1["version"]}) == [
             {"acme-api", "1.16.0"},
             {"acme-web", "9.9.9"}
           ]

    {:reply, filtered, _} = Tools.FindPackage.execute(%{package: "plug", version: "9.9.9"}, frame)
    assert decode(filtered)["count"] == 1
  end

  describe "repositório da aplicação" do
    setup do
      {:ok, source, _} =
        Inventory.create_source(%{
          name: "com-repo",
          stack: "elixir",
          repository_url: "https://github.com/skeleton-elixir/com-repo"
        })

      {:ok, _} = Inventory.ensure_project(source, "production")
      {:ok, _} = Inventory.ensure_project(source, "staging")
      :ok
    end

    test "list_applications e get_application devolvem o link (nil quando não há)", %{
      frame: frame
    } do
      {:reply, listed, _} = Tools.ListApplications.execute(%{}, frame)
      apps = Map.new(decode(listed)["applications"], &{&1["name"], &1["repository"]})
      assert apps["com-repo"] == "https://github.com/skeleton-elixir/com-repo"
      assert apps["acme-api"] == nil

      {:reply, one, _} =
        Tools.GetApplication.execute(%{application: "com-repo", environment: "production"}, frame)

      assert decode(one)["repository"] == "https://github.com/skeleton-elixir/com-repo"
    end

    test "find_application_by_repository: o que o Claude Code faz com `git remote get-url origin`",
         %{frame: frame} do
      {:reply, response, _} =
        Tools.FindApplicationByRepository.execute(
          %{repository: "git@github.com:Skeleton-Elixir/com-repo.git"},
          frame
        )

      assert %{"matches" => [match], "hint" => nil} = decode(response)
      assert match["application"] == "com-repo"
      assert match["stack"] == "elixir"
      assert Enum.sort(match["environments"]) == ["production", "staging"]
      assert match["repository"] == "https://github.com/skeleton-elixir/com-repo"
    end

    test "sem aplicação cadastrada com esse repositório: lista vazia e uma dica, não um erro", %{
      frame: frame
    } do
      {:reply, response, _} =
        Tools.FindApplicationByRepository.execute(
          %{repository: "https://github.com/skeleton-elixir/nao-existe"},
          frame
        )

      assert {:reply, %{isError: false}, _} = {:reply, response, nil}
      assert %{"matches" => [], "hint" => hint} = decode(response)
      assert hint =~ "tela Tokens"
    end

    test "o schema exige o repositório" do
      assert "repository" in Tools.FindApplicationByRepository.input_schema()["required"]
    end
  end

  test "schemas exigem os parâmetros certos" do
    assert "application" in Tools.GetApplication.input_schema()["required"]
    assert "package" in Tools.FindPackage.input_schema()["required"]
  end
end
