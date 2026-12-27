defmodule App.SkillsTest do
  use ExUnit.Case, async: false

  alias App.Skills

  @skill "skeleton-app-vision-security-review"

  describe "a skill que acompanha o skeleton-app-vision" do
    test "aparece em list/0 com frontmatter válido" do
      assert %{
               "uri" => "skill://skeleton-app-vision-security-review/SKILL.md",
               "frontmatter" => fm
             } =
               Enum.find(Skills.list(), &(&1["frontmatter"]["name"] == @skill))

      assert fm["description"] =~ "vulnerabilidades"
      assert fm["metadata"] == %{"version" => "0.3.0"}
    end

    test "lista todos os arquivos com digest e tamanho corretos" do
      {:ok, entry} = Skills.get("skill://#{@skill}/SKILL.md")

      uris = Enum.map(entry["resources"], & &1["uri"])
      assert "skill://#{@skill}/SKILL.md" in uris
      assert "skill://#{@skill}/references/fontes-de-cve.md" in uris
      assert "skill://#{@skill}/references/severidade-e-alcancabilidade.md" in uris
      assert "skill://#{@skill}/references/modelo-de-relatorio.md" in uris

      for %{"uri" => "skill://" <> path, "digest" => digest, "size" => size} <- entry["resources"] do
        [skill, rel] = String.split(path, "/", parts: 2)
        {:ok, content} = Skills.read(skill, rel)

        assert size == byte_size(content)
        assert digest == "sha256:" <> Base.encode16(:crypto.hash(:sha256, content), case: :lower)
      end
    end

    test "o SKILL.md só cita ferramentas que o servidor realmente tem" do
      {:ok, text} = Skills.read(@skill, "SKILL.md")
      tools = Regex.scan(~r/`([a-z_]+)`/, text) |> Enum.map(&List.last/1) |> MapSet.new()

      real = ~w(list_applications get_application list_components find_package get_dependency_path
                list_findings submit_findings dismiss_finding find_application_by_repository)

      for tool <- real, do: assert(tool in tools, "o SKILL.md não menciona #{tool}")
    end

    test "list_result/0 e get_result/1 seguem o formato da especificação" do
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
  end

  describe "leitura segura de arquivos" do
    test "só entrega arquivos que a skill lista" do
      assert {:ok, _} = Skills.read(@skill, "references/fontes-de-cve.md")
      assert Skills.read(@skill, "references/nao-existe.md") == :error
    end

    test "recusa saída da pasta e caminhos esquisitos" do
      for path <- [
            "../../../mix.exs",
            "references/../SKILL.md",
            "/etc/passwd",
            "..",
            "",
            ".hidden",
            "a/../../b"
          ] do
        assert Skills.read(@skill, path) == :error, "deveria recusar #{inspect(path)}"
      end

      for skill <- ["..", "../..", "App-Vision", "app vision", "", "/etc"] do
        assert Skills.read(skill, "SKILL.md") == :error,
               "deveria recusar a skill #{inspect(skill)}"
      end
    end

    test "uri desconhecida em get/1" do
      assert Skills.get("skill://nada/SKILL.md") == :error
      assert Skills.get(nil) == :error
    end
  end

  describe "skills inválidas são ignoradas, não derrubam a lista" do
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

    test "só entra a skill bem formada", %{root: root} do
      write_skill(root, "boa", "---\nname: boa\ndescription: Uma skill boa\n---\n\n# Boa\n")
      write_skill(root, "nome-errado", "---\nname: outro-nome\ndescription: x\n---\n")
      write_skill(root, "sem-descricao", "---\nname: sem-descricao\n---\n")
      write_skill(root, "sem-frontmatter", "# só texto\n")
      write_skill(root, "Maiusculas", "---\nname: Maiusculas\ndescription: x\n---\n")

      assert [%{"frontmatter" => %{"name" => "boa"}}] = Skills.list()
    end

    test "sem a pasta de skills a lista é vazia", %{root: root} do
      File.rm_rf!(root)
      assert Skills.list() == []
    end

    test "arquivo fora da lista da skill não é lido, mesmo existindo no disco", %{root: root} do
      write_skill(root, "boa", "---\nname: boa\ndescription: ok\n---\n")
      File.write!(Path.join(root, "segredo.txt"), "não pode vazar")

      assert Skills.read("boa", "../segredo.txt") == :error
      assert {:ok, _} = Skills.read("boa", "SKILL.md")
    end
  end

  describe "parse_frontmatter/1" do
    test "chaves simples, aspas e mapa aninhado" do
      text =
        "---\nname: x\ndescription: \"com: dois-pontos\"\nmetadata:\n  version: \"1.2.3\"\n  autor: time\n---\n\ncorpo"

      assert {:ok, fm} = Skills.parse_frontmatter(text)
      assert fm["name"] == "x"
      assert fm["description"] == "com: dois-pontos"
      assert fm["metadata"] == %{"version" => "1.2.3", "autor" => "time"}
    end

    test "sem frontmatter é erro" do
      assert Skills.parse_frontmatter("# título\n") == {:error, :no_frontmatter}
    end
  end
end
