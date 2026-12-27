defmodule App.InventoryRepositoryTest do
  use App.DataCase, async: true

  alias App.Inventory
  alias App.Inventory.Source

  defp create(attrs) do
    {:ok, source, _token} =
      Inventory.create_source(Map.merge(%{name: "app", stack: "elixir"}, attrs))

    source
  end

  describe "repository_key/1 (identidade do repositório)" do
    @same "github.com/skeleton-elixir/skeleton_app_vision"

    test "as formas de escrever o mesmo repositório dão a mesma identidade" do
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

    test "repositórios diferentes (ou de outro host) não se confundem" do
      refute Source.repository_key("https://github.com/skeleton-elixir/outro") == @same

      refute Source.repository_key("https://gitlab.com/skeleton-elixir/skeleton_app_vision") ==
               @same

      refute Source.repository_key("https://github.com/outraorg/skeleton-app-vision") == @same
    end

    test "o que não dá para entender é nil" do
      for bad <- [
            nil,
            "",
            "   ",
            "skeleton-app-vision",
            "github.com/skeleton-elixir/skeleton_app_vision",
            "https://github.com",
            "https://github.com/so-org",
            42
          ] do
        assert Source.repository_key(bad) == nil, inspect(bad)
      end
    end
  end

  describe "validação do link" do
    defp errors_for(url),
      do: %Source{} |> Source.repository_changeset(%{repository_url: url}) |> errors_on()

    test "aceita https, ssh e a forma curta do git" do
      for url <- [
            "https://github.com/skeleton-elixir/skeleton_app_vision",
            "http://git.interno.local/time/app",
            "git@github.com:skeleton-elixir/skeleton_app_vision.git",
            "ssh://git@github.com/skeleton-elixir/skeleton_app_vision.git"
          ] do
        assert errors_for(url) == %{}, url
      end
    end

    test "recusa usuário e senha ou token dentro da URL (o campo aparece na tela e vai para o MCP)" do
      for url <- [
            "https://usuario:senha@github.com/skeleton-elixir/app",
            "https://ghp_abcdefghijklmnop@github.com/skeleton-elixir/app",
            "https://x-access-token:abc@github.com/skeleton-elixir/app"
          ] do
        assert %{repository_url: [msg]} = errors_for(url)
        assert msg =~ "sem usuário e senha", url
      end
    end

    test "recusa o que não é endereço de repositório, inclusive esquemas perigosos" do
      for url <- [
            "github.com/skeleton-elixir/app",
            "javascript:alert(1)",
            "ftp://x.com/a/b",
            "https://github.com/a b",
            "só texto",
            "https://",
            "data:text/html,<b>"
          ] do
        assert %{repository_url: _} = errors_for(url), url
      end
    end

    test "limite de tamanho" do
      assert %{repository_url: [msg]} =
               errors_for("https://github.com/org/" <> String.duplicate("a", 300))

      assert msg =~ "300"
    end

    test "espaços nas pontas saem; vazio limpa" do
      source = create(%{repository_url: "  https://github.com/skeleton-elixir/app  "})
      assert source.repository_url == "https://github.com/skeleton-elixir/app"

      assert {:ok, cleared} = Inventory.update_source_repository(source, "   ")
      assert cleared.repository_url == nil
    end

    test "repository_href converte ssh em https e não devolve link para o que não é web" do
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

  describe "guardar e achar" do
    test "cria com repositório e atualiza depois" do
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

    test "find_sources_by_repository acha por qualquer forma de escrita, com os ambientes" do
      source =
        create(%{name: "acme-api", repository_url: "https://github.com/skeleton-elixir/acme-api"})

      {:ok, _} = Inventory.ensure_project(source, "production")
      {:ok, _} = Inventory.ensure_project(source, "staging")
      create(%{name: "outro", repository_url: "https://github.com/skeleton-elixir/outro"})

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

    test "monorepo: duas aplicações no mesmo repositório voltam as duas" do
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

    test "sem repositório cadastrado, ou com texto sem sentido, não acha nada" do
      create(%{name: "sem-repo"})

      assert Inventory.find_sources_by_repository("https://github.com/skeleton-elixir/qualquer") ==
               []

      assert Inventory.find_sources_by_repository("") == []
      assert Inventory.find_sources_by_repository(nil) == []
    end
  end
end
