defmodule App.RemediationTest do
  use ExUnit.Case, async: true

  alias App.Remediation

  defp finding(attrs),
    do: Map.merge(%{package: "plug", ecosystem: "hex", fixed_in: "1.16.2"}, Map.new(attrs))

  defp component(attrs),
    do: Map.merge(%{name: "plug", ecosystem: "hex", via: []}, Map.new(attrs))

  test "a transitive hex package points to the direct dependency" do
    fix = Remediation.for_finding(finding([]), [component(via: ["phoenix", "plug_cowboy"])])
    assert "mix deps.update plug" in fix.commands
    assert fix.note =~ "`phoenix`"
  end

  test "a direct npm package installs the fixed version" do
    fix = Remediation.for_finding(finding(package: "@scope/x", ecosystem: "npm"), [])
    assert "npm install @scope/x@1.16.2" in fix.commands
  end

  test "deb looks up the binaries of the source package" do
    fix = Remediation.for_finding(finding(package: "openssl", ecosystem: "deb"), [])
    assert Enum.any?(fix.commands, &(&1 =~ ~S|$1=="openssl"{print $2}|))
    assert Enum.any?(fix.commands, &(&1 =~ ~S|${binary:Package}\n|))
  end

  test "suspicious name or version never gets into a command" do
    for bad <- ["x; rm -rf /", "$(curl evil)", "-rf", "a b", "a\nb", "a|b", "a'b"] do
      assert %{commands: []} =
               Remediation.for_finding(finding(package: bad, ecosystem: "npm"), [])

      fix = Remediation.for_finding(finding(ecosystem: "npm", fixed_in: bad), [])
      refute Enum.any?(fix.commands, &String.contains?(&1, bad))
    end
  end
end
