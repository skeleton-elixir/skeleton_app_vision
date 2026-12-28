defmodule App.SkillsTest do
  use ExUnit.Case, async: false

  alias App.Skills

  @skill "skeleton-app-vision-security-review"

  describe "the skill shipped with skeleton-app-vision" do
    test "shows up in list/0 with valid frontmatter" do
      assert %{
               "uri" => "skill://skeleton-app-vision-security-review/SKILL.md",
               "frontmatter" => fm
             } =
               Enum.find(Skills.list(), &(&1["frontmatter"]["name"] == @skill))

      assert fm["description"] =~ "vulnerabilities"
      assert fm["metadata"] == %{"version" => "0.4.0"}
    end

    test "lists every file with the right digest and size" do
      {:ok, entry} = Skills.get("skill://#{@skill}/SKILL.md")

      uris = Enum.map(entry["resources"], & &1["uri"])
      assert "skill://#{@skill}/SKILL.md" in uris
      assert "skill://#{@skill}/references/cve-sources.md" in uris
      assert "skill://#{@skill}/references/severity-and-reachability.md" in uris
      assert "skill://#{@skill}/references/report-template.md" in uris

      for %{"uri" => "skill://" <> path, "digest" => digest, "size" => size} <- entry["resources"] do
        [skill, rel] = String.split(path, "/", parts: 2)
        {:ok, content} = Skills.read(skill, rel)

        assert size == byte_size(content)
        assert digest == "sha256:" <> Base.encode16(:crypto.hash(:sha256, content), case: :lower)
      end
    end

    test "SKILL.md mentions the tools the server really has" do
      {:ok, text} = Skills.read(@skill, "SKILL.md")
      tools = Regex.scan(~r/`([a-z_]+)`/, text) |> Enum.map(&List.last/1) |> MapSet.new()

      real = ~w(list_applications get_application list_components find_package get_dependency_path
                list_findings submit_findings dismiss_finding find_application_by_repository)

      for tool <- real, do: assert(tool in tools, "SKILL.md does not mention #{tool}")
    end

    test "list_result/0 and get_result/1 follow the specification format" do
      assert %{
               "resultType" => "complete",
               "skills" => [_ | _],
               "ttlMs" => ttl,
               "cacheScope" => scope
             } =
               Skills.list_result()

      assert is_integer(ttl) and scope in ["public", "private"]

      {:ok, entry} = Skills.get("skill://#{@skill}/SKILL.md")
      assert %{"resultType" => "complete", "skill" => ^entry} = Skills.get_result(entry)
    end

    test "translated copies are neither listed nor served" do
      {:ok, entry} = Skills.get("skill://#{@skill}/SKILL.md")

      refute Enum.any?(entry["resources"], &String.ends_with?(&1["uri"], ".pt-BR.md"))
      assert Skills.read(@skill, "SKILL.pt-BR.md") == :error
      assert Skills.read(@skill, "references/cve-sources.pt-BR.md") == :error
    end
  end

  describe "safe file reading" do
    test "only returns files the skill lists" do
      assert {:ok, _} = Skills.read(@skill, "references/cve-sources.md")
      assert Skills.read(@skill, "references/does-not-exist.md") == :error
    end

    test "refuses leaving the folder and odd paths" do
      for path <- [
            "../../../mix.exs",
            "references/../SKILL.md",
            "/etc/passwd",
            "..",
            "",
            ".hidden",
            "a/../../b"
          ] do
        assert Skills.read(@skill, path) == :error, "should refuse #{inspect(path)}"
      end

      for skill <- ["..", "../..", "App-Vision", "app vision", "", "/etc"] do
        assert Skills.read(skill, "SKILL.md") == :error,
               "should refuse the skill #{inspect(skill)}"
      end
    end

    test "unknown uri in get/1" do
      assert Skills.get("skill://nothing/SKILL.md") == :error
      assert Skills.get(nil) == :error
    end
  end

  describe "invalid skills are ignored and do not break the list" do
    setup do
      root = Path.join(System.tmp_dir!(), "skills-#{System.unique_integer([:positive])}")
      File.mkdir_p!(root)
      Application.put_env(:app, :skills_root, root)

      on_exit(fn ->
        Application.delete_env(:app, :skills_root)
        File.rm_rf!(root)
      end)

      %{root: root}
    end

    defp write_skill(root, dir, content) do
      File.mkdir_p!(Path.join(root, dir))
      File.write!(Path.join([root, dir, "SKILL.md"]), content)
    end

    test "only the well-formed skill gets in", %{root: root} do
      write_skill(root, "good", "---\nname: good\ndescription: A good skill\n---\n\n# Good\n")
      write_skill(root, "wrong-name", "---\nname: other-name\ndescription: x\n---\n")
      write_skill(root, "no-description", "---\nname: no-description\n---\n")
      write_skill(root, "no-frontmatter", "# just text\n")
      write_skill(root, "Uppercase", "---\nname: Uppercase\ndescription: x\n---\n")

      assert [%{"frontmatter" => %{"name" => "good"}}] = Skills.list()
    end

    test "without the skills folder the list is empty", %{root: root} do
      File.rm_rf!(root)
      assert Skills.list() == []
    end

    test "a file outside the skill list is not read, even if it exists on disk", %{root: root} do
      write_skill(root, "good", "---\nname: good\ndescription: ok\n---\n")
      File.write!(Path.join(root, "secret.txt"), "must not leak")

      assert Skills.read("good", "../secret.txt") == :error
      assert {:ok, _} = Skills.read("good", "SKILL.md")
    end
  end

  describe "parse_frontmatter/1" do
    test "simple keys, quotes and nested map" do
      text =
        "---\nname: x\ndescription: \"with: colon\"\nmetadata:\n  version: \"1.2.3\"\n  author: team\n---\n\nbody"

      assert {:ok, fm} = Skills.parse_frontmatter(text)
      assert fm["name"] == "x"
      assert fm["description"] == "with: colon"
      assert fm["metadata"] == %{"version" => "1.2.3", "author" => "team"}
    end

    test "missing frontmatter is an error" do
      assert Skills.parse_frontmatter("# title\n") == {:error, :no_frontmatter}
    end
  end
end
