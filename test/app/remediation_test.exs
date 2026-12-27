defmodule App.RemediationTest do
  use ExUnit.Case, async: true

  alias App.Remediation

  defp finding(attrs),
    do: Map.merge(%{package: "plug", ecosystem: "hex", fixed_in: "1.16.2"}, Map.new(attrs))

  defp component(attrs),
    do: Map.merge(%{name: "plug", ecosystem: "hex", via: []}, Map.new(attrs))

  test "hex transitivo aponta a dependência direta" do
    fix = Remediation.for_finding(finding([]), [component(via: ["phoenix", "plug_cowboy"])])
    assert "mix deps.update plug" in fix.commands
    assert fix.note =~ "`phoenix`"
  end

  test "npm direto instala a versão corrigida" do
    fix = Remediation.for_finding(finding(package: "@scope/x", ecosystem: "npm"), [])
    assert "npm install @scope/x@1.16.2" in fix.commands
  end

  test "deb procura os binários do pacote-fonte" do
    fix = Remediation.for_finding(finding(package: "openssl", ecosystem: "deb"), [])
    assert Enum.any?(fix.commands, &(&1 =~ ~S|$1=="openssl"{print $2}|))
    assert Enum.any?(fix.commands, &(&1 =~ ~S|${binary:Package}\n|))
  end

  test "nome ou versão suspeitos nunca entram em comando" do
    for bad <- ["x; rm -rf /", "$(curl evil)", "-rf", "a b", "a\nb", "a|b", "a'b"] do
      assert %{commands: []} =
               Remediation.for_finding(finding(package: bad, ecosystem: "npm"), [])

      fix = Remediation.for_finding(finding(ecosystem: "npm", fixed_in: bad), [])
      refute Enum.any?(fix.commands, &String.contains?(&1, bad))
    end
  end
end
