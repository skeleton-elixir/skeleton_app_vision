# DEMO data: five `demo-*` applications with inventory and findings, to see the panel filled.
# Everything goes through the same paths as the libs and the agents (Inventory + Findings). Delete them
# on the Tokens screen (Delete) or with `App.Inventory.delete_source/1`. Running again does not duplicate.
alias App.{Findings, Inventory, Repo}

hex = fn name, version, extra -> Map.merge(%{"ecosystem" => "hex", "name" => name, "version" => version, "direct" => false}, extra) end
npm = fn name, version, extra -> Map.merge(%{"ecosystem" => "npm", "name" => name, "version" => version, "direct" => false}, extra) end
d = %{"direct" => true, "loaded" => true}

elixir_rt = fn el, otp -> [%{"name" => "Elixir", "version" => el}, %{"name" => "Erlang/OTP", "version" => otp}] end
os = fn name, rel, kernel -> %{"name" => name, "release" => rel, "kernel" => kernel} end

apps = [
  %{name: "demo-acme-api", stack: "elixir", env: "production",
    os: os.("Debian GNU/Linux 12", "bookworm", "6.1.0-25"), runtime: elixir_rt.("1.17.3", "27.1"),
    components: [hex.("phoenix", "1.7.14", d), hex.("phoenix_live_view", "1.0.0", d), hex.("ecto_sql", "3.12.1", d),
      hex.("postgrex", "0.19.1", d), hex.("bandit", "1.5.7", d), hex.("oban", "2.18.3", d), hex.("req", "0.5.6", d),
      hex.("swoosh", "1.17.2", d), hex.("plug", "1.16.0", %{"via" => ["phoenix"]}), hex.("jason", "1.4.4", %{"via" => ["phoenix"]}),
      hex.("telemetry", "1.3.0", %{"via" => ["phoenix"]})]},
  %{name: "demo-acme-billing", stack: "elixir", env: "production",
    os: os.("Alpine Linux", "3.18", "6.1.0-25"), runtime: elixir_rt.("1.16.2", "26.2"),
    components: [hex.("phoenix", "1.7.10", d), hex.("ecto_sql", "3.11.3", d), hex.("stripity_stripe", "3.1.1", d),
      hex.("oban", "2.17.4", d), hex.("plug", "1.15.2", %{"via" => ["phoenix"]}), hex.("finch", "0.17.0", %{"via" => ["stripity_stripe"]}),
      hex.("decimal", "2.1.1", %{"via" => ["ecto_sql"]})]},
  %{name: "demo-acme-web", stack: "react", env: "production",
    os: os.("Ubuntu 24.04 LTS", "noble", "6.8.0-45"), runtime: [%{"name" => "Node.js", "version" => "20.17.0"}, %{"name" => "pnpm", "version" => "9.12.0"}],
    components: [npm.("next", "14.2.5", d), npm.("react", "18.3.1", d), npm.("axios", "1.7.2", d), npm.("zod", "3.23.8", d),
      npm.("react-dom", "18.3.1", %{"via" => ["next"]}), npm.("tailwindcss", "3.4.10", d)]},
  %{name: "demo-acme-admin", stack: "react", env: "production",
    os: os.("Debian GNU/Linux 12", "bookworm", "6.1.0-25"), runtime: [%{"name" => "Node.js", "version" => "22.9.0"}],
    components: [npm.("react", "18.2.0", d), npm.("vite", "5.4.2", d), npm.("axios", "1.6.8", d), npm.("zustand", "4.5.5", d),
      npm.("react-router-dom", "6.26.0", d), npm.("@tanstack/react-query", "5.51.0", d)]},
  %{name: "demo-acme-mobile", stack: "react_native", env: "production",
    os: os.("Ubuntu 24.04 LTS (CI)", "noble", "6.8.0-45"), runtime: [%{"name" => "Node.js", "version" => "20.17.0"}, %{"name" => "Expo SDK", "version" => "51"}],
    components: [npm.("react-native", "0.74.5", d), npm.("expo", "51.0.28", d), npm.("react-native-webview", "13.8.6", d),
      npm.("react-native-mmkv", "2.12.2", d), npm.("axios", "1.7.2", d), npm.("react-native-svg", "15.2.0", %{"via" => ["expo"]})]}
]

projects =
  for a <- apps, into: %{} do
    source =
      case Enum.find(Inventory.list_sources(), &(&1.name == a.name)) do
        nil -> {:ok, s, _token} = Inventory.create_source(%{name: a.name, stack: a.stack}); s
        s -> s
      end

    {:ok, project} = Inventory.ensure_project(source, a.env)
    {:ok, _} = Inventory.record_snapshot(project, %{
      "started_at" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "lib" => %{"name" => "skeleton_app_vision", "version" => "0.1.0"},
      "os" => a.os, "runtime" => a.runtime, "components" => a.components})
    {a.name, project}
  end

f = fn pkg, eco, ver, fixed, sev, id, title, rec, extra ->
  Map.merge(%{advisory_id: id, package: pkg, ecosystem: eco, installed_version: ver, fixed_in: fixed, severity: sev, title: title, recommendation: rec}, extra)
end

Findings.submit(projects["demo-acme-api"], "Claude", [
  f.("plug", "hex", "1.16.0", "1.16.2", "high", "CVE-2026-21044", "Malformed multipart header allows excessive memory consumption.", "mix deps.update plug", %{reachability: "reachable", evidence: "lib/app_web/endpoint.ex:14 uses Plug.Parsers with multipart"})])

Findings.submit(projects["demo-acme-mobile"], "Claude", [
  f.("react-native-webview", "npm", "13.8.6", "13.12.1", "high", "CVE-2026-25503", "JavaScript execution from an untrusted origin through a custom scheme.", "pnpm up react-native-webview@13.12.1", %{reachability: "reachable", evidence: "src/screens/Help.tsx:22 opens an external URL"}),
  f.("react-native-mmkv", "npm", "2.12.2", "2.12.4", "medium", "CVE-2026-16642", "Predictable default encryption key when none is provided.", "pnpm up react-native-mmkv@2.12.4", %{reachability: "unreachable", evidence: "The app always provides the key in src/storage.ts:5"})])

Findings.submit(projects["demo-acme-web"], "GPT", [
  f.("axios", "npm", "1.7.2", "1.7.4", "medium", "CVE-2026-27731", "SSRF with an absolute URL when baseURL is configured.", "pnpm up axios@1.7.4", %{affected_from: "1.3.2"})])

IO.puts("demo ok: #{map_size(projects)} applications")
