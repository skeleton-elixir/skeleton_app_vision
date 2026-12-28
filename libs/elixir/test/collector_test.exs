defmodule Skeleton.AppVision.CollectorTest do
  use ExUnit.Case, async: false

  alias Skeleton.AppVision.Collector

  describe "dependency_paths/3" do
    # root → a → b → c ; root → d ; e is loose (loaded but nothing depends on it)
    @graph %{root: [:a, :d, :kernel], a: [:b], b: [:c, :a], c: [], d: [:b], e: []}
    defp deps(app), do: Map.get(@graph, app, [])

    test "direct ones have an empty path; transitive ones, the path that brought them" do
      paths = Collector.dependency_paths(:root, [:a, :b, :c, :d, :e], &deps/1)

      assert paths[:a] == []
      assert paths[:d] == []
      assert paths[:b] == [:a]
      assert paths[:c] == [:a, :b]
    end

    test "the path is the shortest one, not the first found" do
      graph = %{root: [:a, :z], a: [:b], z: [:b], b: []}
      paths = Collector.dependency_paths(:root, [:a, :z, :b], &Map.get(graph, &1, []))
      assert paths[:b] in [[:a], [:z]]
      assert length(paths[:b]) == 1
    end

    test "the path goes through an app that is not in the output (the lib itself)" do
      graph = %{root: [:self], self: [:req], req: [:finch], finch: []}
      paths = Collector.dependency_paths(:root, [:self, :req, :finch], &Map.get(graph, &1, []))

      assert paths[:self] == []
      assert paths[:req] == [:self]
      assert paths[:finch] == [:self, :req]
    end

    test "cycles do not hang" do
      graph = %{root: [:a], a: [:b], b: [:a]}
      paths = Collector.dependency_paths(:root, [:a, :b], &Map.get(graph, &1, []))
      assert paths == %{a: [], b: [:a]}
    end

    test "apps outside the Hex list (OTP) are ignored; an app without a path is absent" do
      paths = Collector.dependency_paths(:root, [:a, :b, :c, :d, :e], &deps/1)
      refute Map.has_key?(paths, :kernel)
      refute Map.has_key?(paths, :e)
    end
  end

  describe "collect/1 on a real VM" do
    setup do
      %{inventory: Collector.collect(:skeleton_app_vision)}
    end

    test "includes the environment only when given" do
      refute Map.has_key?(Collector.collect(:skeleton_app_vision), "environment")
      assert Collector.collect(:skeleton_app_vision, "staging")["environment"] == "staging"
    end

    test "has the shape the server expects", %{inventory: inv} do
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

    test "Hex dependencies come with direct/transitive and path", %{inventory: inv} do
      by_name = Map.new(inv["components"], &{&1["name"], &1})

      assert %{"ecosystem" => "hex", "direct" => true, "via" => []} = by_name["req"]
      assert %{"direct" => false, "via" => via} = by_name["finch"]
      assert List.first(via) == "req"
    end

    test "what is only reachable through the lib does not become \"direct\" (host without own deps)" do
      # host = an app that does not exist as a loaded application: nothing is reachable from it
      inv = Collector.collect(:missing_app)
      by_name = Map.new(inv["components"], &{&1["name"], &1})

      assert %{"direct" => false, "via" => []} = by_name["req"]
      refute Enum.any?(inv["components"], & &1["direct"])
    end

    test "neither OTP, Elixir nor the lib itself count as dependencies", %{inventory: inv} do
      names = Enum.map(inv["components"], & &1["name"])

      refute Enum.any?(
               ~w(kernel stdlib crypto ssl logger elixir skeleton_app_vision),
               &(&1 in names)
             )
    end

    test "is JSON serialisable and carries nothing but names and versions", %{inventory: inv} do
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

    # Touches process environment variables: cannot run in parallel with other tests.
    @moduletag :git_sha

    test "with nothing configured, the inventory has no commit" do
      assert Collector.git_sha() == nil
      refute Map.has_key?(Collector.collect(:skeleton_app_vision), "git_sha")
    end

    test "reads the build variable and puts it in the inventory" do
      System.put_env("GIT_SHA", " 0123abc ")
      assert Collector.git_sha() == "0123abc"
      assert Collector.collect(:skeleton_app_vision)["git_sha"] == "0123abc"
    end

    test "config beats the variable, and SKELETON_APP_VISION_GIT_SHA beats the others" do
      System.put_env("GITHUB_SHA", "aaaaaaa")
      System.put_env("SKELETON_APP_VISION_GIT_SHA", "bbbbbbb")
      assert Collector.git_sha() == "bbbbbbb"

      Application.put_env(:skeleton_app_vision, :git_sha, "ccccccc")
      assert Collector.git_sha() == "ccccccc"
    end

    test "an empty variable is ignored" do
      System.put_env("GIT_SHA", "  ")
      assert Collector.git_sha() == nil
    end
  end
end
