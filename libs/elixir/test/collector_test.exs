defmodule Skeleton.AppVision.CollectorTest do
  use ExUnit.Case, async: false

  alias Skeleton.AppVision.Collector

  describe "dependency_paths/3" do
    # raiz → a → b → c ; raiz → d ; e solto (carregado mas ninguém depende)
    @graph %{root: [:a, :d, :kernel], a: [:b], b: [:c, :a], c: [], d: [:b], e: []}
    defp deps(app), do: Map.get(@graph, app, [])

    test "diretas têm caminho vazio; transitivas, o caminho que as trouxe" do
      paths = Collector.dependency_paths(:root, [:a, :b, :c, :d, :e], &deps/1)

      assert paths[:a] == []
      assert paths[:d] == []
      assert paths[:b] == [:a]
      assert paths[:c] == [:a, :b]
    end

    test "o caminho é o mais curto, não o primeiro encontrado" do
      graph = %{root: [:a, :z], a: [:b], z: [:b], b: []}
      paths = Collector.dependency_paths(:root, [:a, :z, :b], &Map.get(graph, &1, []))
      assert paths[:b] in [[:a], [:z]]
      assert length(paths[:b]) == 1
    end

    test "o caminho atravessa um app que não aparece na saída (a própria lib)" do
      graph = %{root: [:self], self: [:req], req: [:finch], finch: []}
      paths = Collector.dependency_paths(:root, [:self, :req, :finch], &Map.get(graph, &1, []))

      assert paths[:self] == []
      assert paths[:req] == [:self]
      assert paths[:finch] == [:self, :req]
    end

    test "ciclos não travam" do
      graph = %{root: [:a], a: [:b], b: [:a]}
      paths = Collector.dependency_paths(:root, [:a, :b], &Map.get(graph, &1, []))
      assert paths == %{a: [], b: [:a]}
    end

    test "apps fora da lista Hex (OTP) são ignorados; app sem caminho não aparece" do
      paths = Collector.dependency_paths(:root, [:a, :b, :c, :d, :e], &deps/1)
      refute Map.has_key?(paths, :kernel)
      refute Map.has_key?(paths, :e)
    end
  end

  describe "collect/1 numa VM real" do
    setup do
      %{inventory: Collector.collect(:skeleton_app_vision)}
    end

    test "inclui o ambiente só quando informado" do
      refute Map.has_key?(Collector.collect(:skeleton_app_vision), "environment")
      assert Collector.collect(:skeleton_app_vision, "staging")["environment"] == "staging"
    end

    test "tem o formato que o servidor espera", %{inventory: inv} do
      assert is_binary(inv["started_at"])
      assert inv["lib"] == %{"name" => "skeleton_app_vision", "version" => "0.1.0"}
      assert is_binary(inv["os"]["name"]) and inv["os"]["name"] != ""

      assert %{"name" => "Elixir", "version" => version} =
               Enum.find(inv["runtime"], &(&1["name"] == "Elixir"))

      assert version == System.version()
      assert Enum.any?(inv["runtime"], &(&1["name"] == "Erlang/OTP"))

      root = to_string(:code.root_dir())
      major = to_string(:erlang.system_info(:otp_release))
      full = File.read!(Path.join([root, "releases", major, "OTP_VERSION"])) |> String.trim()

      assert Enum.find(inv["runtime"], &(&1["name"] == "Erlang/OTP"))["version"] == full
    end

    test "dependências Hex vêm com direta/transitiva e caminho", %{inventory: inv} do
      by_name = Map.new(inv["components"], &{&1["name"], &1})

      assert %{"ecosystem" => "hex", "direct" => true, "via" => []} = by_name["req"]
      assert %{"direct" => false, "via" => via} = by_name["finch"]
      assert List.first(via) == "req"
    end

    test "quem só é alcançável pela própria lib não vira \"direta\" (host sem deps próprias)" do
      # host = um app que não existe como aplicação carregada: nada é alcançável a partir dele
      inv = Collector.collect(:app_inexistente)
      by_name = Map.new(inv["components"], &{&1["name"], &1})

      assert %{"direct" => false, "via" => []} = by_name["req"]
      refute Enum.any?(inv["components"], & &1["direct"])
    end

    test "nem OTP, nem Elixir, nem a própria lib entram como dependência", %{inventory: inv} do
      names = Enum.map(inv["components"], & &1["name"])

      refute Enum.any?(
               ~w(kernel stdlib crypto ssl logger elixir skeleton_app_vision),
               &(&1 in names)
             )
    end

    test "é serializável em JSON e não carrega nada além de nomes e versões", %{inventory: inv} do
      assert {:ok, json} = Jason.encode(inv)
      refute json =~ "token"
      refute json =~ "password"

      assert Enum.all?(
               inv["components"],
               &(Map.keys(&1) |> Enum.sort() == ~w(direct ecosystem loaded name version via))
             )
    end
  end

  describe "git_sha/0" do
    @vars ~w(SKELETON_APP_VISION_GIT_SHA GIT_SHA SOURCE_COMMIT GITHUB_SHA COMMIT_SHA)

    setup do
      saved = Map.new(@vars, &{&1, System.get_env(&1)})
      Enum.each(@vars, &System.delete_env/1)
      Application.delete_env(:skeleton_app_vision, :git_sha)

      on_exit(fn ->
        Application.delete_env(:skeleton_app_vision, :git_sha)

        Enum.each(saved, fn
          {k, nil} -> System.delete_env(k)
          {k, v} -> System.put_env(k, v)
        end)
      end)
    end

    # Mexe em variáveis de ambiente do processo: não pode rodar em paralelo com outros testes.
    @moduletag :git_sha

    test "sem nada configurado, o inventário vai sem commit" do
      assert Collector.git_sha() == nil
      refute Map.has_key?(Collector.collect(:skeleton_app_vision), "git_sha")
    end

    test "lê a variável do build e coloca no inventário" do
      System.put_env("GIT_SHA", " 0123abc ")
      assert Collector.git_sha() == "0123abc"
      assert Collector.collect(:skeleton_app_vision)["git_sha"] == "0123abc"
    end

    test "a configuração vence a variável, e SKELETON_APP_VISION_GIT_SHA vence as demais" do
      System.put_env("GITHUB_SHA", "aaaaaaa")
      System.put_env("SKELETON_APP_VISION_GIT_SHA", "bbbbbbb")
      assert Collector.git_sha() == "bbbbbbb"

      Application.put_env(:skeleton_app_vision, :git_sha, "ccccccc")
      assert Collector.git_sha() == "ccccccc"
    end

    test "variável vazia é ignorada" do
      System.put_env("GIT_SHA", "  ")
      assert Collector.git_sha() == nil
    end
  end
end
