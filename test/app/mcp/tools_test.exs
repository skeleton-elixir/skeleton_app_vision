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

  test "list_applications returns both apps with counts", %{frame: frame} do
    assert {:reply, %{isError: false} = response, _} = Tools.ListApplications.execute(%{}, frame)
    %{"applications" => apps} = decode(response)

    assert Enum.map(apps, & &1["name"]) == ["acme-api", "acme-web"]
    assert Enum.find(apps, &(&1["name"] == "acme-api"))["components"] == 3
    assert Enum.all?(apps, & &1["has_inventory"])
  end

  test "get_application returns OS and runtime", %{frame: frame} do
    {:reply, response, _} = Tools.GetApplication.execute(%{application: "acme-api"}, frame)
    data = decode(response)

    assert data["inventory"]["os"]["name"] == "Debian GNU/Linux 12"
    assert [%{"name" => "Elixir"} | _] = data["inventory"]["runtime"]
  end

  test "a missing application becomes a tool error with a hint", %{frame: frame} do
    assert {:reply, %{isError: true} = response, _} =
             Tools.GetApplication.execute(%{application: "does-not-exist"}, frame)

    assert [%{"text" => text}] = response.content
    assert text =~ "list_applications"
  end

  test "the same name in two environments requires environment", %{frame: frame} do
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

  test "list_components filters by scope and name", %{frame: frame} do
    {:reply, all, _} = Tools.ListComponents.execute(%{application: "acme-api"}, frame)
    assert decode(all)["total"] == 3

    {:reply, transitive, _} =
      Tools.ListComponents.execute(%{application: "acme-api", scope: "transitive"}, frame)

    assert Enum.map(decode(transitive)["components"], & &1["name"]) == ["openssl", "plug"]

    {:reply, query, _} =
      Tools.ListComponents.execute(%{application: "acme-api", query: "PHOE"}, frame)

    assert [%{"name" => "phoenix"}] = decode(query)["components"]
  end

  test "name search treats % and _ as text, not as wildcards", %{frame: frame} do
    {:reply, response, _} =
      Tools.ListComponents.execute(%{application: "acme-api", query: "%"}, frame)

    assert decode(response)["total"] == 0
  end

  test "get_dependency_path shows what brought the package in", %{frame: frame} do
    {:reply, response, _} =
      Tools.GetDependencyPath.execute(%{application: "acme-web", package: "plug"}, frame)

    assert [%{"direct" => false, "path" => ["x", "y", "plug"]}] = decode(response)["occurrences"]
  end

  test "get_dependency_path of a missing package is an error", %{frame: frame} do
    assert {:reply, %{isError: true}, _} =
             Tools.GetDependencyPath.execute(
               %{application: "acme-web", package: "nothing"},
               frame
             )
  end

  test "find_package finds the package in the right apps", %{frame: frame} do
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

  describe "application repository" do
    setup do
      {:ok, source, _} =
        Inventory.create_source(%{
          name: "with-repo",
          stack: "elixir",
          repository_url: "https://github.com/skeleton-elixir/with-repo"
        })

      {:ok, _} = Inventory.ensure_project(source, "production")
      {:ok, _} = Inventory.ensure_project(source, "staging")
      :ok
    end

    test "list_applications and get_application return the link (nil when there is none)", %{
      frame: frame
    } do
      {:reply, listed, _} = Tools.ListApplications.execute(%{}, frame)
      apps = Map.new(decode(listed)["applications"], &{&1["name"], &1["repository"]})
      assert apps["with-repo"] == "https://github.com/skeleton-elixir/with-repo"
      assert apps["acme-api"] == nil

      {:reply, one, _} =
        Tools.GetApplication.execute(
          %{application: "with-repo", environment: "production"},
          frame
        )

      assert decode(one)["repository"] == "https://github.com/skeleton-elixir/with-repo"
    end

    test "find_application_by_repository: what Claude Code does with `git remote get-url origin`",
         %{frame: frame} do
      {:reply, response, _} =
        Tools.FindApplicationByRepository.execute(
          %{repository: "git@github.com:Skeleton-Elixir/with-repo.git"},
          frame
        )

      assert %{"matches" => [match], "hint" => nil} = decode(response)
      assert match["application"] == "with-repo"
      assert match["stack"] == "elixir"
      assert Enum.sort(match["environments"]) == ["production", "staging"]
      assert match["repository"] == "https://github.com/skeleton-elixir/with-repo"
    end

    test "no application registered with that repository: empty list and a hint, not an error", %{
      frame: frame
    } do
      {:reply, response, _} =
        Tools.FindApplicationByRepository.execute(
          %{repository: "https://github.com/skeleton-elixir/does-not-exist"},
          frame
        )

      assert {:reply, %{isError: false}, _} = {:reply, response, nil}
      assert %{"matches" => [], "hint" => hint} = decode(response)
      assert hint =~ "Tokens screen"
    end

    test "the schema requires the repository" do
      assert "repository" in Tools.FindApplicationByRepository.input_schema()["required"]
    end
  end

  test "schemas require the right parameters" do
    assert "application" in Tools.GetApplication.input_schema()["required"]
    assert "package" in Tools.FindPackage.input_schema()["required"]
  end
end
