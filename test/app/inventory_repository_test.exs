defmodule App.InventoryRepositoryTest do
  use App.DataCase, async: true

  alias App.Inventory
  alias App.Inventory.Source

  defp create(attrs) do
    {:ok, source, _token} =
      Inventory.create_source(Map.merge(%{name: "app", stack: "elixir"}, attrs))

    source
  end

  describe "repository_key/1 (repository identity)" do
    @same "github.com/skeleton-elixir/skeleton_app_vision"

    test "the ways of writing the same repository give the same identity" do
      for url <- [
            "https://github.com/skeleton-elixir/skeleton_app_vision",
            "https://github.com/skeleton-elixir/skeleton_app_vision.git",
            "https://github.com/Skeleton-Elixir/Skeleton_App_Vision",
            "https://github.com/skeleton-elixir/skeleton_app_vision/",
            "https://github.com/skeleton-elixir/skeleton_app_vision/tree/main/apps/web",
            "git@github.com:skeleton-elixir/skeleton_app_vision.git",
            "ssh://git@github.com/skeleton-elixir/skeleton_app_vision.git",
            "https://github.com:443/skeleton-elixir/skeleton_app_vision",
            "  https://github.com/skeleton-elixir/skeleton_app_vision \n"
          ] do
        assert Source.repository_key(url) == @same, url
      end
    end

    test "different repositories (or another host) are not mixed up" do
      refute Source.repository_key("https://github.com/skeleton-elixir/other") == @same

      refute Source.repository_key("https://gitlab.com/skeleton-elixir/skeleton_app_vision") ==
               @same

      refute Source.repository_key("https://github.com/otherorg/skeleton-app-vision") == @same
    end

    test "what cannot be understood is nil" do
      for bad <- [
            nil,
            "",
            "   ",
            "skeleton-app-vision",
            "github.com/skeleton-elixir/skeleton_app_vision",
            "https://github.com",
            "https://github.com/org-only",
            42
          ] do
        assert Source.repository_key(bad) == nil, inspect(bad)
      end
    end
  end

  describe "link validation" do
    defp errors_for(url),
      do: %Source{} |> Source.repository_changeset(%{repository_url: url}) |> errors_on()

    test "accepts https, ssh and git's short form" do
      for url <- [
            "https://github.com/skeleton-elixir/skeleton_app_vision",
            "http://git.internal.local/team/app",
            "git@github.com:skeleton-elixir/skeleton_app_vision.git",
            "ssh://git@github.com/skeleton-elixir/skeleton_app_vision.git"
          ] do
        assert errors_for(url) == %{}, url
      end
    end

    test "rejects user and password or token inside the URL (the field shows on screen and goes to MCP)" do
      for url <- [
            "https://user:password@github.com/skeleton-elixir/app",
            "https://ghp_abcdefghijklmnop@github.com/skeleton-elixir/app",
            "https://x-access-token:abc@github.com/skeleton-elixir/app"
          ] do
        assert %{repository_url: [msg]} = errors_for(url)
        assert msg =~ "no username or password", url
      end
    end

    test "rejects what is not a repository address, including dangerous schemes" do
      for url <- [
            "github.com/skeleton-elixir/app",
            "javascript:alert(1)",
            "ftp://x.com/a/b",
            "https://github.com/a b",
            "just text",
            "https://",
            "data:text/html,<b>"
          ] do
        assert %{repository_url: _} = errors_for(url), url
      end
    end

    test "size limit" do
      assert %{repository_url: [msg]} =
               errors_for("https://github.com/org/" <> String.duplicate("a", 300))

      assert msg =~ "300"
    end

    test "surrounding spaces are removed; empty clears" do
      source = create(%{repository_url: "  https://github.com/skeleton-elixir/app  "})
      assert source.repository_url == "https://github.com/skeleton-elixir/app"

      assert {:ok, cleared} = Inventory.update_source_repository(source, "   ")
      assert cleared.repository_url == nil
    end

    test "repository_href turns ssh into https and gives no link for what is not web" do
      assert Source.repository_href("git@github.com:skeleton-elixir/app.git") ==
               "https://github.com/skeleton-elixir/app"

      assert Source.repository_href("ssh://git@github.com/skeleton-elixir/app") ==
               "https://github.com/skeleton-elixir/app"

      assert Source.repository_href("https://github.com/skeleton-elixir/app") ==
               "https://github.com/skeleton-elixir/app"

      assert Source.repository_href(nil) == nil
      assert Source.repository_href("javascript:alert(1)") == nil
    end
  end

  describe "saving and finding" do
    test "creates with a repository and updates it later" do
      source = create(%{name: "acme-api"})
      assert source.repository_url == nil

      assert {:ok, updated} =
               Inventory.update_source_repository(
                 source,
                 "https://github.com/skeleton-elixir/acme-api"
               )

      assert Inventory.get_source!(source.id).repository_url == updated.repository_url

      assert {:error, changeset} =
               Inventory.update_source_repository(updated, "https://token@github.com/a/b")

      assert %{repository_url: _} = errors_on(changeset)

      assert Inventory.get_source!(source.id).repository_url ==
               "https://github.com/skeleton-elixir/acme-api"
    end

    test "find_sources_by_repository finds by any way of writing it, with the environments" do
      source =
        create(%{name: "acme-api", repository_url: "https://github.com/skeleton-elixir/acme-api"})

      {:ok, _} = Inventory.ensure_project(source, "production")
      {:ok, _} = Inventory.ensure_project(source, "staging")
      create(%{name: "other", repository_url: "https://github.com/skeleton-elixir/other"})

      for url <- [
            "git@github.com:skeleton-elixir/acme-api.git",
            "https://github.com/Skeleton-Elixir/Acme-API/",
            "ssh://git@github.com/skeleton-elixir/acme-api"
          ] do
        assert [found] = Inventory.find_sources_by_repository(url), url
        assert found.name == "acme-api"

        assert found.projects |> Enum.map(& &1.environment) |> Enum.sort() == [
                 "production",
                 "staging"
               ]
      end
    end

    test "monorepo: two applications in the same repository both come back" do
      create(%{
        name: "web",
        repository_url: "https://github.com/skeleton-elixir/monorepo/tree/main/apps/web"
      })

      create(%{
        name: "admin",
        repository_url: "https://github.com/skeleton-elixir/monorepo/tree/main/apps/admin"
      })

      assert "git@github.com:skeleton-elixir/monorepo.git"
             |> Inventory.find_sources_by_repository()
             |> Enum.map(& &1.name)
             |> Enum.sort() == ["admin", "web"]
    end

    test "with no registered repository, or meaningless text, nothing is found" do
      create(%{name: "no-repo"})

      assert Inventory.find_sources_by_repository("https://github.com/skeleton-elixir/whatever") ==
               []

      assert Inventory.find_sources_by_repository("") == []
      assert Inventory.find_sources_by_repository(nil) == []
    end
  end
end
