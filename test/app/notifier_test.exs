defmodule App.NotifierTest do
  use App.DataCase, async: false

  import App.InventoryFixtures

  alias App.{Findings, Inventory, Notifier, Repo, StaleWatcher}

  @url "http://hooks.test/alerta"

  defp payload(version) do
    valid_payload(%{
      "components" => [%{"ecosystem" => "hex", "name" => "plug", "version" => version}]
    })
  end

  defp finding(extra \\ %{}) do
    Map.merge(
      %{
        advisory_id: "CVE-2026-21044",
        package: "plug",
        ecosystem: "hex",
        installed_version: "1.16.0",
        fixed_in: "1.16.2",
        severity: "high",
        title: "Multipart malformado"
      },
      extra
    )
  end

  # Cada chamada ao webhook vira uma mensagem no processo do teste.
  setup do
    test = self()

    Req.Test.stub(Notifier, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:webhook, Jason.decode!(body)})
      Plug.Conn.send_resp(conn, 200, "ok")
    end)

    Application.put_env(:app, :notify_webhook_url, @url)
    on_exit(fn -> Application.delete_env(:app, :notify_webhook_url) end)

    {project, _} = project_fixture(%{name: "acme-api"})
    {:ok, _} = Inventory.record_snapshot(project, payload("1.16.0"))
    %{project: project}
  end

  test "sem webhook configurado, não envia nada", %{project: project} do
    Application.delete_env(:app, :notify_webhook_url)
    {:ok, _} = Findings.submit(project, "claude", [finding()])
    refute_received {:webhook, _}
  end

  test "achado novo alto avisa, com pacote, versão, correção e link", %{project: project} do
    {:ok, _} = Findings.submit(project, "claude", [finding()])

    assert_received {:webhook, %{"text" => text, "content" => text}}
    assert text =~ "acme-api (production)"
    assert text =~ "HIGH: plug 1.16.0, corrigido na 1.16.2"
    assert text =~ "CVE-2026-21044"
    assert text =~ "/findings"
    refute_received {:webhook, _}
  end

  test "severidade baixa não incomoda, e reenviar o mesmo achado não avisa de novo", %{
    project: project
  } do
    {:ok, _} = Findings.submit(project, "claude", [finding(%{severity: "low"})])
    refute_received {:webhook, _}

    {:ok, _} =
      Findings.submit(project, "claude", [
        finding(%{advisory_id: "CVE-2026-1", package: "plug", severity: "critical"})
      ])

    assert_received {:webhook, _}

    {:ok, _} =
      Findings.submit(project, "claude", [
        finding(%{advisory_id: "CVE-2026-1", severity: "critical"})
      ])

    refute_received {:webhook, _}
  end

  test "vários achados num envio viram uma mensagem só", %{project: project} do
    items = for n <- 1..7, do: finding(%{advisory_id: "CVE-2026-#{n}0", package: "plug"})
    {:ok, _} = Findings.submit(project, "claude", items)

    assert_received {:webhook, %{"text" => text}}
    assert text =~ "7 achado(s) novo(s)"
    assert text =~ "… e mais 2"
    refute_received {:webhook, _}
  end

  test "a aplicação que recebe o achado por propagação também é avisada", %{project: project} do
    {other, _} = project_fixture(%{name: "acme-billing"})
    {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))

    {:ok, _} = Findings.submit(project, "claude", [finding()])

    assert_received {:webhook, %{"text" => first}}
    assert_received {:webhook, %{"text" => second}}
    texts = [first, second]

    assert Enum.any?(
             texts,
             &(&1 =~ "acme-billing (production)" and
                 &1 =~ "propagado de acme-api (production), mesma versão")
           )
  end

  test "webhook fora do ar não atrapalha o envio do achado", %{project: project} do
    Req.Test.stub(Notifier, fn conn -> Req.Test.transport_error(conn, :econnrefused) end)

    assert {:ok, %{results: [%{action: "created"}]}} =
             Findings.submit(project, "claude", [finding()])

    Req.Test.stub(Notifier, fn conn -> Plug.Conn.send_resp(conn, 500, "erro") end)
    assert :ok = Notifier.notify("teste")
  end

  test "ambiente com avisos desligados não recebe aviso de achado", %{project: project} do
    {:ok, _} = Inventory.set_project_notify(project, false)

    {:ok, _} = Findings.submit(Inventory.get_project!(project.id), "claude", [finding()])

    refute_received {:webhook, _}
  end

  describe "aplicação que parou de reportar" do
    defp age(project, hours) do
      at =
        DateTime.utc_now() |> DateTime.add(-hours * 3600, :second) |> DateTime.truncate(:second)

      project |> Ecto.Changeset.change(last_seen_at: at) |> Repo.update!()
    end

    test "avisa uma vez só e volta a valer depois que ela reporta", %{project: project} do
      age(project, 10)

      assert StaleWatcher.check() == 1
      assert_received {:webhook, %{"text" => text}}
      assert text =~ "acme-api (production) não reporta há 10 h"

      assert StaleWatcher.check() == 0
      refute_received {:webhook, _}

      Inventory.heartbeat(Inventory.get_project!(project.id), nil)
      assert Inventory.get_project!(project.id).stale_notified_at == nil

      age(Inventory.get_project!(project.id), 10)
      assert StaleWatcher.check() == 1
    end

    test "ambiente com avisos desligados não é vigiado, e religar volta a valer", %{
      project: project
    } do
      {:ok, _} = Inventory.set_project_notify(project, false)
      age(Inventory.get_project!(project.id), 10)
      assert StaleWatcher.check() == 0
      refute_received {:webhook, _}

      {:ok, _} = Inventory.set_project_notify(Inventory.get_project!(project.id), true)
      assert StaleWatcher.check() == 1
    end

    test "dentro do prazo não avisa", %{project: project} do
      age(project, 2)
      assert StaleWatcher.check() == 0
    end

    test "React não é vigiado: a lib só roda no build", %{} do
      {web, _} = project_fixture(%{name: "acme-web", stack: "react"})
      {:ok, _} = Inventory.record_snapshot(web, payload("1.16.0"))
      age(web, 500)

      assert StaleWatcher.check() == 0
    end
  end
end
