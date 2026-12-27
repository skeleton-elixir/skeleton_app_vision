defmodule App.FindingsTest do
  use App.DataCase, async: true

  import App.InventoryFixtures

  alias Anubis.Server.Frame
  alias App.{Findings, Inventory}
  alias App.Mcp.Tools

  defp payload(plug_version, extra \\ []) do
    valid_payload(%{
      "components" =>
        [
          %{"ecosystem" => "hex", "name" => "phoenix", "version" => "1.7.14"},
          %{
            "ecosystem" => "hex",
            "name" => "plug",
            "version" => plug_version,
            "direct" => false,
            "via" => ["phoenix"]
          }
        ] ++ extra
    })
  end

  defp finding(overrides \\ %{}) do
    Map.merge(
      %{
        advisory_id: "CVE-2026-21044",
        package: "plug",
        ecosystem: "hex",
        installed_version: "1.16.0",
        fixed_in: "1.16.2",
        severity: "high",
        title: "Multipart malformado consome memória",
        recommendation: "mix deps.update plug"
      },
      overrides
    )
  end

  setup do
    {project, _token} = project_fixture()
    {:ok, _} = Inventory.record_snapshot(project, payload("1.16.0"))
    %{project: project}
  end

  describe "submit/3" do
    test "cria o achado e devolve o status atual", %{project: project} do
      assert {:ok, %{results: [result], counts: counts}} =
               Findings.submit(project, "Claude", [finding()])

      assert result.action == "created"
      assert result.status == "open"
      assert counts == %{"open" => 1, "resolved" => 0, "dismissed" => 0}
    end

    test "reenviar o mesmo achado atualiza, não duplica", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      {:ok, %{results: [result]}} =
        Findings.submit(project, "Claude", [finding(%{severity: "critical"})])

      assert result.action == "updated"
      [stored] = Findings.list(project)
      assert stored.report_count == 2
      assert stored.severity == "critical"
      assert length(Findings.list(project)) == 1
    end

    test "rejeita envio vazio e acima do limite", %{project: project} do
      assert {:error, _} = Findings.submit(project, "Claude", [])
      assert {:error, msg} = Findings.submit(project, "Claude", List.duplicate(finding(), 101))
      assert msg =~ "100"
    end
  end

  describe "reconciliação com o inventário" do
    test "app sobe com a versão corrigida → achado resolvido sozinho", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))
      Findings.reconcile(project)

      [f] = Findings.list(project)
      assert f.status == "resolved"
      assert f.resolution == "auto_version_changed"
      assert f.current_version == "1.16.2"
      assert f.resolved_snapshot_id != nil
    end

    test "versão mudou mas ainda abaixo da corrigida → continua aberto", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.1"))
      Findings.reconcile(project)

      [f] = Findings.list(project)
      assert f.status == "open"
      assert f.current_version == "1.16.1"
    end

    test "mesma versão → continua aberto", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])
      Findings.reconcile(project)
      assert [%{status: "open"}] = Findings.list(project)
    end

    test "pacote removido → resolvido", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      only_phoenix =
        valid_payload(%{
          "components" => [%{"ecosystem" => "hex", "name" => "phoenix", "version" => "1.7.14"}]
        })

      {:ok, _} = Inventory.record_snapshot(project, only_phoenix)

      [f] = Findings.list(project)
      assert f.status == "resolved"
      assert f.resolution == "auto_package_removed"
    end

    test "sem fixed_in, qualquer mudança de versão resolve", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding(%{fixed_in: nil})])
      {:ok, _} = Inventory.record_snapshot(project, payload("1.17.0"))

      assert [%{status: "resolved"}] = Findings.list(project)
    end

    test "versões não semver (1.16 vs 1.16.2) comparam sem quebrar", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding(%{fixed_in: "1.16"})])
      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.1"))

      assert [%{status: "resolved"}] = Findings.list(project)
    end

    test "aplicação sem inventário nunca resolve às cegas" do
      {project, _} = project_fixture(%{name: "sem-inventario"})
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      assert [%{status: "open"}] = Findings.list(project)
    end
  end

  describe "comparar com o que foi enviado antes" do
    test "a próxima chamada mostra o que foi resolvido desde o último envio", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))
      Findings.reconcile(project)

      other =
        finding(%{
          advisory_id: "CVE-2026-9",
          package: "phoenix",
          installed_version: "1.7.14",
          severity: "medium",
          title: "Outro"
        })

      {:ok, %{resolved_since_last_report: resolved, counts: counts}} =
        Findings.submit(project, "Claude", [other])

      assert [%{package: "plug", status: "resolved", current_version: "1.16.2"}] = resolved
      assert counts == %{"open" => 1, "resolved" => 1, "dismissed" => 0}
    end

    test "o que já era resolvido antes do último envio não reaparece", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])
      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))
      Findings.reconcile(project)

      {:ok, %{resolved_since_last_report: first}} =
        Findings.submit(project, "Claude", [
          finding(%{advisory_id: "CVE-A", package: "phoenix", installed_version: "1.7.14"})
        ])

      assert length(first) == 1

      {:ok, %{resolved_since_last_report: second}} =
        Findings.submit(project, "Claude", [
          finding(%{advisory_id: "CVE-A", package: "phoenix", installed_version: "1.7.14"})
        ])

      assert second == []
    end

    test "reportar algo que o inventário já desmente volta como resolvido", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])
      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))
      Findings.reconcile(project)

      # o agente, com dados velhos, reporta de novo a versão antiga
      {:ok, %{results: [r]}} = Findings.submit(project, "Claude", [finding()])
      assert r.action == "reopened"
      assert r.status == "resolved"
      assert r.current_version == "1.16.2"
    end

    test "descartado pelo agente não reabre", %{project: project} do
      {:ok, %{results: [r]}} = Findings.submit(project, "Claude", [finding()])
      f = Findings.get(project, r.id)
      {:ok, _} = Findings.dismiss(f, "Claude", "função não alcançável")

      {:ok, %{results: [again]}} = Findings.submit(project, "GPT", [finding()])
      assert again.action == "ignored_dismissed"
      assert [%{status: "dismissed", resolution_note: note}] = Findings.list(project)
      assert note =~ "Claude"
    end

    test "cada agente tem o seu próprio 'último envio'", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])
      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))
      Findings.reconcile(project)

      # o GPT nunca reportou nada: vê tudo que já foi resolvido
      other = finding(%{advisory_id: "CVE-B", package: "phoenix", installed_version: "1.7.14"})
      {:ok, %{resolved_since_last_report: resolved}} = Findings.submit(project, "GPT", [other])
      assert [%{package: "plug"}] = resolved
    end
  end

  describe "a mesma vulnerabilidade com ids diferentes (aliases)" do
    test "CVE de um agente e GHSA de outro viram um único achado", %{project: project} do
      {:ok, %{results: [a]}} =
        Findings.submit(project, "Claude", [
          finding(%{advisory_id: "CVE-2026-21044", aliases: ["GHSA-aaaa-bbbb-cccc"]})
        ])

      {:ok, %{results: [b]}} =
        Findings.submit(project, "GPT", [
          finding(%{advisory_id: "GHSA-aaaa-bbbb-cccc", aliases: []})
        ])

      assert a.action == "created"
      assert b.action == "updated"
      assert a.id == b.id
      assert [one] = Findings.list(project)
      assert one.advisory_id == "CVE-2026-21044"
      assert one.report_count == 2
      assert one.reported_by == "GPT"
    end

    test "o CVE vira o id principal e os ids se acumulam", %{project: project} do
      {:ok, _} = Findings.submit(project, "GPT", [finding(%{advisory_id: "GHSA-aaaa-bbbb-cccc"})])

      {:ok, _} =
        Findings.submit(project, "Claude", [
          finding(%{
            advisory_id: "CVE-2026-21044",
            aliases: ["ghsa-aaaa-bbbb-cccc", "OSV-2026-1"]
          })
        ])

      assert [f] = Findings.list(project)
      assert f.advisory_id == "CVE-2026-21044"
      assert Enum.sort(f.aliases) == ["CVE-2026-21044", "GHSA-AAAA-BBBB-CCCC", "OSV-2026-1"]
    end

    test "vulnerabilidades diferentes no mesmo pacote continuam separadas", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding(%{advisory_id: "CVE-2026-1"})])

      {:ok, _} =
        Findings.submit(project, "Claude", [finding(%{advisory_id: "CVE-2026-2", title: "Outra"})])

      assert length(Findings.list(project)) == 2
    end

    test "mesmo id em pacotes diferentes não se mistura", %{project: project} do
      {:ok, _} =
        Findings.submit(project, "Claude", [
          finding(%{advisory_id: "CVE-2026-1", package: "plug"})
        ])

      {:ok, _} =
        Findings.submit(project, "Claude", [
          finding(%{advisory_id: "CVE-2026-1", package: "phoenix", installed_version: "1.7.14"})
        ])

      assert length(Findings.list(project)) == 2
    end

    test "o resumo para o agente traz os aliases", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding(%{aliases: ["GHSA-x-y-z"]})])
      assert [%{aliases: aliases}] = project |> Findings.list() |> Enum.map(&Findings.summary/1)
      assert "GHSA-X-Y-Z" in aliases
    end
  end

  describe "propagação para outras aplicações" do
    setup do
      {other, _} = project_fixture(%{name: "acme-billing"})
      %{other: other}
    end

    defp open_for(project), do: Findings.list(project, "open")

    test "mesma versão em outra aplicação vira achado propagado exato", %{
      project: project,
      other: other
    } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert [propagated] = open_for(other)
      assert propagated.origin == "propagated"
      assert propagated.confidence == "exact"
      assert propagated.propagated_from == "acme-api (production)"
      assert propagated.reported_by == "skeleton-app-vision"
      assert propagated.reachability == nil
      assert propagated.installed_version == "1.16.0"
    end

    test "versão abaixo da corrigida é provável; sem faixa afetada não é certeza", %{
      project: project,
      other: other
    } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.15.3"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert [%{confidence: "probable", installed_version: "1.15.3"}] = open_for(other)
    end

    test "affected_from exclui versões anteriores à faixa afetada", %{
      project: project,
      other: other
    } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.15.3"))
      {:ok, _} = Findings.submit(project, "claude", [finding(%{affected_from: "1.16.0"})])

      assert open_for(other) == []
    end

    test "versão já corrigida ou pacote ausente não recebem nada", %{
      project: project,
      other: other
    } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.2"))
      {third, _} = project_fixture(%{name: "acme-web"})

      {:ok, _} =
        Inventory.record_snapshot(
          third,
          valid_payload(%{
            "components" => [%{"ecosystem" => "hex", "name" => "phoenix", "version" => "1.7.14"}]
          })
        )

      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert open_for(other) == []
      assert open_for(third) == []
    end

    test "aplicação que chega depois já entra sinalizada", %{project: project, other: other} do
      {:ok, _} = Findings.submit(project, "claude", [finding()])
      assert open_for(other) == []

      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      assert Findings.propagate_to(other) == 1
      assert [%{origin: "propagated", confidence: "exact"}] = open_for(other)

      # repetir não duplica
      assert Findings.propagate_to(other) == 0
      assert length(open_for(other)) == 1
    end

    test "outros ambientes da mesma aplicação também recebem", %{project: project} do
      staging = environment_fixture(project, "staging")
      {:ok, _} = Inventory.record_snapshot(staging, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert [%{propagated_from: "acme-api (production)"}] = open_for(staging)
    end

    test "propagado resolve sozinho quando a aplicação sobe com a versão corrigida", %{
      project: project,
      other: other
    } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])
      assert [_] = open_for(other)

      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.2"))
      assert open_for(other) == []
      assert [%{status: "resolved", origin: "propagated"}] = Findings.list(other, "resolved")
    end

    test "descartar no destino não afeta a origem, e propagação não reabre descartado", %{
      project: project,
      other: other
    } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])
      [propagated] = open_for(other)
      {:ok, _} = Findings.dismiss(propagated, "claude", "não usamos multipart")

      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert open_for(other) == []
      assert [%{status: "dismissed"}] = Findings.list(other, "dismissed")
      assert [%{status: "open", origin: "agent"}] = open_for(project)
    end

    test "o agente confirma um propagado: vira confirmado e acumula alcançabilidade", %{
      project: project,
      other: other
    } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      {:ok, %{results: [%{action: "updated"}]}} =
        Findings.submit(other, "gpt", [finding(%{reachability: "unreachable"})])

      assert [%{origin: "agent", confidence: "confirmed", propagated_from: nil} = f] =
               open_for(other)

      assert f.reachability == "unreachable"
    end

    test "achado propagado não se propaga de novo", %{project: project, other: other} do
      {third, _} = project_fixture(%{name: "acme-web"})
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      {:ok, _} = Inventory.record_snapshot(third, payload("1.16.0"))
      assert Findings.propagate_to(third) == 1
      assert [%{propagated_from: "acme-api (production)"}] = open_for(third)
    end

    test "o resumo mostra origem e confiança para o agente", %{project: project, other: other} do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.15.3"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert %{
               origin: "propagated",
               confidence: "probable",
               propagated_from: "acme-api (production)"
             } =
               other |> open_for() |> hd() |> Findings.summary()
    end
  end

  describe "tools do MCP" do
    setup %{project: project} do
      frame = Frame.assign(%Frame{}, %{agent_token: %{name: "Claude"}})
      %{frame: frame, project: project}
    end

    defp decode(%{content: [%{"text" => text}]}), do: Jason.decode!(text)

    test "submit_findings e list_findings fecham o ciclo", %{frame: frame, project: project} do
      {:reply, %{isError: false} = submitted, _} =
        Tools.SubmitFindings.execute(%{application: project.name, findings: [finding()]}, frame)

      assert %{"results" => [%{"action" => "created"}]} = decode(submitted)

      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))

      {:reply, listed, _} = Tools.ListFindings.execute(%{application: project.name}, frame)
      assert %{"total" => 1, "findings" => [f]} = decode(listed)
      assert f["status"] == "resolved"
      assert f["reported_version"] == "1.16.0"
      assert f["current_version"] == "1.16.2"
      assert f["reported_by"] == "Claude"

      {:reply, only_open, _} =
        Tools.ListFindings.execute(%{application: project.name, status: "open"}, frame)

      assert %{"total" => 0} = decode(only_open)
    end

    test "acesso somente leitura consulta, mas não grava nem descarta", %{project: project} do
      read_frame = Frame.assign(%Frame{}, %{agent_token: %{name: "Leitor", scope: "read"}})
      {:ok, %{results: [r]}} = Findings.submit(project, "Claude", [finding()])

      {:reply, listed, _} = Tools.ListFindings.execute(%{application: project.name}, read_frame)
      assert %{"total" => 1} = decode(listed)

      {:reply, %{isError: true} = denied, _} =
        Tools.SubmitFindings.execute(
          %{application: project.name, findings: [finding(%{package: "outro"})]},
          read_frame
        )

      assert [%{"text" => text}] = denied.content
      assert text =~ "somente leitura"
      assert length(Findings.list(project)) == 1

      {:reply, %{isError: true}, _} =
        Tools.DismissFinding.execute(
          %{application: project.name, finding_id: r.id, reason: "falso positivo"},
          read_frame
        )

      assert [%{status: "open"}] = Findings.list(project)
    end

    test "acesso com gravação segue funcionando", %{project: project} do
      write_frame = Frame.assign(%Frame{}, %{agent_token: %{name: "Escritor", scope: "write"}})

      assert {:reply, %{isError: false}, _} =
               Tools.SubmitFindings.execute(
                 %{application: project.name, findings: [finding()]},
                 write_frame
               )
    end

    test "dismiss_finding exige achado da própria aplicação", %{frame: frame, project: project} do
      {:ok, %{results: [r]}} = Findings.submit(project, "Claude", [finding()])

      {other, _} = project_fixture(%{name: "outra-app"})

      assert {:reply, %{isError: true}, _} =
               Tools.DismissFinding.execute(
                 %{application: other.name, finding_id: r.id, reason: "teste de acesso"},
                 frame
               )

      assert {:reply, %{isError: false}, _} =
               Tools.DismissFinding.execute(
                 %{application: project.name, finding_id: r.id, reason: "falso positivo"},
                 frame
               )
    end

    test "o schema de submit_findings exige os campos do achado" do
      schema = Tools.SubmitFindings.input_schema()
      assert "findings" in schema["required"]
      item = schema["properties"]["findings"]["items"]
      assert "package" in item["required"]
      assert "severity" in item["required"]
    end
  end
end
