defmodule AppWeb.SettingsLiveTest do
  use AppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias App.{Notifier, Settings}

  @url "https://hooks.slack.com/services/T000/B000/segredo1234"

  setup do
    test = self()

    Req.Test.stub(Notifier, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:webhook, conn.host, Jason.decode!(body)})
      Plug.Conn.send_resp(conn, 200, "ok")
    end)

    Application.delete_env(:app, :notify_webhook_url)
    :ok
  end

  defp form_params(overrides) do
    Map.merge(
      %{
        webhook_url: "",
        notify_findings: "true",
        notify_stale: "true",
        stale_after_hours: "6"
      },
      overrides
    )
  end

  test "a engrenagem do cabeçalho leva às configurações", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    view |> element("#nav-settings") |> render_click()
    assert_redirect(view, ~p"/settings")
  end

  test "sem webhook, avisa que não há avisos", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    assert has_element?(view, "#webhook-none")
    refute has_element?(view, "#webhook-current")
    assert has_element?(view, "#webhook-howto")
  end

  test "salva o webhook, mostra só mascarado e o usa nos avisos", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    view |> form("#settings-form", settings: form_params(%{webhook_url: @url})) |> render_submit()

    assert Settings.webhook_url() == @url
    assert has_element?(view, "#webhook-current", "hooks.slack.com")
    assert has_element?(view, "#webhook-current", "1234")
    refute render(view) =~ "segredo1234"

    Notifier.notify("olá")
    assert_received {:webhook, "hooks.slack.com", %{"text" => "olá"}}
  end

  test "URL inválida é recusada e não grava", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    html =
      view
      |> form("#settings-form", settings: form_params(%{webhook_url: "isso não é url"}))
      |> render_submit()

    assert html =~ "use o endereço completo do webhook"
    assert Settings.webhook_url() == nil
  end

  test "deixar a URL em branco mantém a atual", %{conn: conn} do
    Settings.put("webhook_url", @url)
    {:ok, view, _html} = live(conn, ~p"/settings")

    view
    |> form("#settings-form", settings: form_params(%{notify_stale: "false"}))
    |> render_submit()

    assert Settings.webhook_url() == @url
    refute Settings.notify_stale?()
    assert Settings.notify_findings?()
  end

  test "horas fora de 1 a 720 são recusadas", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    html =
      view
      |> form("#settings-form", settings: form_params(%{stale_after_hours: "0"}))
      |> render_submit()

    assert html =~ "informe de 1 a 720 horas"

    view
    |> form("#settings-form", settings: form_params(%{stale_after_hours: "12"}))
    |> render_submit()

    assert Settings.stale_after_hours() == 12
  end

  test "mensagem de teste usa a URL digitada, mesmo antes de salvar", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    view |> form("#settings-form", settings: form_params(%{webhook_url: @url})) |> render_change()
    view |> element("#test-webhook") |> render_click()

    assert_received {:webhook, "hooks.slack.com", %{"text" => text}}
    assert text =~ "Teste do skeleton-app-vision"
    assert Settings.webhook_url() == nil
  end

  test "teste sem nenhum webhook explica o problema", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    html = view |> element("#test-webhook") |> render_click()

    assert html =~ "Nenhum webhook configurado"
    refute_received {:webhook, _, _}
  end

  test "teste com webhook que falha mostra o erro", %{conn: conn} do
    Req.Test.stub(Notifier, fn conn -> Plug.Conn.send_resp(conn, 404, "no_service") end)
    Settings.put("webhook_url", @url)
    {:ok, view, _html} = live(conn, ~p"/settings")

    html = view |> element("#test-webhook") |> render_click()

    assert html =~ "HTTP 404"
  end

  test "remover o webhook para os avisos", %{conn: conn} do
    Settings.put("webhook_url", @url)
    {:ok, view, _html} = live(conn, ~p"/settings")

    view |> element("#remove-webhook") |> render_click()

    assert Settings.webhook_url() == nil
    assert has_element?(view, "#webhook-none")
  end

  test "a variável da stack vale quando nada foi salvo na tela", %{conn: conn} do
    Application.put_env(:app, :notify_webhook_url, @url)
    on_exit(fn -> Application.delete_env(:app, :notify_webhook_url) end)

    {:ok, view, _html} = live(conn, ~p"/settings")

    assert has_element?(view, "#webhook-current", "NOTIFY_WEBHOOK_URL")
    refute has_element?(view, "#remove-webhook")
  end

  test "interruptor desligado impede o aviso de achado", %{conn: _conn} do
    Settings.put("webhook_url", @url)
    Settings.put("notify_findings", "false")

    {project, _} = App.InventoryFixtures.project_fixture()

    {:ok, _} =
      App.Inventory.record_snapshot(
        project,
        App.InventoryFixtures.valid_payload(%{
          "components" => [%{"ecosystem" => "hex", "name" => "plug", "version" => "1.16.0"}]
        })
      )

    {:ok, _} =
      App.Findings.submit(project, "claude", [
        %{
          package: "plug",
          ecosystem: "hex",
          installed_version: "1.16.0",
          severity: "critical",
          title: "grave",
          advisory_id: "CVE-1"
        }
      ])

    refute_received {:webhook, _, _}
  end
end
