defmodule AppWeb.SettingsLiveTest do
  use AppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias App.{Notifier, Settings}

  @url "https://hooks.slack.com/services/T000/B000/secret1234"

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

  test "the header gear leads to the settings", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    view |> element("#nav-settings") |> render_click()
    assert_redirect(view, ~p"/settings")
  end

  test "without a webhook, says there are no alerts", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    assert has_element?(view, "#webhook-none")
    refute has_element?(view, "#webhook-current")
    assert has_element?(view, "#webhook-howto")
  end

  test "saves the webhook, shows it only masked and uses it for alerts", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    view |> form("#settings-form", settings: form_params(%{webhook_url: @url})) |> render_submit()

    assert Settings.webhook_url() == @url
    assert has_element?(view, "#webhook-current", "hooks.slack.com")
    assert has_element?(view, "#webhook-current", "1234")
    refute render(view) =~ "secret1234"

    Notifier.notify("hello")
    assert_received {:webhook, "hooks.slack.com", %{"text" => "hello"}}
  end

  test "an invalid URL is rejected and not stored", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    html =
      view
      |> form("#settings-form", settings: form_params(%{webhook_url: "this is not a url"}))
      |> render_submit()

    assert html =~ "use the full webhook address"
    assert Settings.webhook_url() == nil
  end

  test "leaving the URL blank keeps the current one", %{conn: conn} do
    Settings.put("webhook_url", @url)
    {:ok, view, _html} = live(conn, ~p"/settings")

    view
    |> form("#settings-form", settings: form_params(%{notify_stale: "false"}))
    |> render_submit()

    assert Settings.webhook_url() == @url
    refute Settings.notify_stale?()
    assert Settings.notify_findings?()
  end

  test "hours outside 1 to 720 are rejected", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    html =
      view
      |> form("#settings-form", settings: form_params(%{stale_after_hours: "0"}))
      |> render_submit()

    assert html =~ "enter from 1 to 720 hours"

    view
    |> form("#settings-form", settings: form_params(%{stale_after_hours: "12"}))
    |> render_submit()

    assert Settings.stale_after_hours() == 12
  end

  test "the test message uses the typed URL, even before saving", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    view |> form("#settings-form", settings: form_params(%{webhook_url: @url})) |> render_change()
    view |> element("#test-webhook") |> render_click()

    assert_received {:webhook, "hooks.slack.com", %{"text" => text}}
    assert text =~ "skeleton-app-vision test"
    assert Settings.webhook_url() == nil
  end

  test "testing without any webhook explains the problem", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    html = view |> element("#test-webhook") |> render_click()

    assert html =~ "No webhook configured"
    refute_received {:webhook, _, _}
  end

  test "testing a failing webhook shows the error", %{conn: conn} do
    Req.Test.stub(Notifier, fn conn -> Plug.Conn.send_resp(conn, 404, "no_service") end)
    Settings.put("webhook_url", @url)
    {:ok, view, _html} = live(conn, ~p"/settings")

    html = view |> element("#test-webhook") |> render_click()

    assert html =~ "HTTP 404"
  end

  test "removing the webhook stops the alerts", %{conn: conn} do
    Settings.put("webhook_url", @url)
    {:ok, view, _html} = live(conn, ~p"/settings")

    view |> element("#remove-webhook") |> render_click()

    assert Settings.webhook_url() == nil
    assert has_element?(view, "#webhook-none")
  end

  test "the stack variable applies when nothing was saved on screen", %{conn: conn} do
    Application.put_env(:app, :notify_webhook_url, @url)
    on_exit(fn -> Application.delete_env(:app, :notify_webhook_url) end)

    {:ok, view, _html} = live(conn, ~p"/settings")

    assert has_element?(view, "#webhook-current", "NOTIFY_WEBHOOK_URL")
    refute has_element?(view, "#remove-webhook")
  end

  test "a switched-off toggle prevents the finding alert", %{conn: _conn} do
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
          title: "severe",
          advisory_id: "CVE-1"
        }
      ])

    refute_received {:webhook, _, _}
  end

  test "sets how many versions of the history are kept", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/settings")

    assert view |> form("#history-settings", history: %{versions: "3"}) |> render_submit() =~
             "Settings saved."

    assert App.Settings.history_versions() == 3

    assert view |> form("#history-settings", history: %{versions: "0"}) |> render_submit() =~
             "Enter from 1 to 100 versions."

    assert App.Settings.history_versions() == 3
  end
end
