defmodule AppWeb.FindingsLiveTest do
  use AppWeb.ConnCase

  import App.InventoryFixtures
  import Phoenix.LiveViewTest

  alias App.{Findings, Inventory}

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
        title: "Malformed multipart consumes memory"
      },
      extra
    )
  end

  setup do
    {api, _} = project_fixture(%{name: "acme-api"})
    {web, _} = project_fixture(%{name: "acme-web"})
    {:ok, _} = Inventory.record_snapshot(api, payload("1.16.0"))
    {:ok, _} = Inventory.record_snapshot(web, payload("1.16.0"))
    %{api: api, web: web}
  end

  test "without findings, shows the empty state", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/findings")

    assert has_element?(view, "#findings-empty")
    assert has_element?(view, "#nav-findings")
  end

  test "lists open findings of all applications, with the propagated one marked", %{
    conn: conn,
    api: api,
    web: web
  } do
    {:ok, _} = Findings.submit(api, "claude", [finding()])
    [own] = Findings.list(api, "open")
    [propagated] = Findings.list(web, "open")

    {:ok, view, _html} = live(conn, ~p"/findings")

    assert has_element?(view, "#findings-#{own.id}", "acme-api (production)")
    assert has_element?(view, "#findings-#{propagated.id}", "acme-web (production)")
    assert has_element?(view, "#findings-#{propagated.id}-propagated", "acme-api")
    refute has_element?(view, "#findings-#{own.id}-propagated")
    assert has_element?(view, "#tab-open", "2")
  end

  test "filters by application", %{conn: conn, api: api, web: web} do
    {:ok, _} = Findings.submit(api, "claude", [finding()])
    [own] = Findings.list(api, "open")
    [propagated] = Findings.list(web, "open")

    {:ok, view, _html} = live(conn, ~p"/findings")
    view |> form("#filter-form", filter: %{app: web.id}) |> render_change()
    assert_patch(view, ~p"/findings?#{[status: "open", app: web.id]}")

    assert has_element?(view, "#findings-#{propagated.id}")
    refute has_element?(view, "#findings-#{own.id}")
  end

  test "resolved ones show how they were resolved", %{conn: conn, api: api} do
    {:ok, _} = Findings.submit(api, "claude", [finding()])
    {:ok, _} = Inventory.record_snapshot(api, payload("1.16.2"))
    [resolved] = Findings.list(api, "resolved")

    {:ok, view, _html} = live(conn, ~p"/findings?status=resolved")

    assert has_element?(view, "#findings-#{resolved.id}-resolution", "fixed version")
    refute has_element?(view, "#reopen-#{resolved.id}")
  end

  test "a dismissed one shows the reason and can be reopened", %{conn: conn, api: api} do
    {:ok, _} = Findings.submit(api, "claude", [finding()])
    [open] = Findings.list(api, "open")
    {:ok, _} = Findings.dismiss(open, "claude", "we do not use multipart")

    {:ok, view, _html} = live(conn, ~p"/findings?status=dismissed")
    assert has_element?(view, "#findings-#{open.id}-resolution", "we do not use multipart")

    view |> element("#reopen-#{open.id}") |> render_click()

    assert_patch(view, ~p"/findings?#{[status: "dismissed"]}")
    refute has_element?(view, "#findings-#{open.id}")

    assert [%{status: "open", resolution: nil}] =
             Findings.list(api, "open") |> Enum.filter(&(&1.id == open.id))
  end

  test "an invalid status falls back to open", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/findings?status=junk")
    assert has_element?(view, "#tab-open[aria-current=page]")
  end

  describe "Findings.reopen/1" do
    test "only reopens dismissed ones", %{api: api} do
      {:ok, _} = Findings.submit(api, "claude", [finding()])
      [open] = Findings.list(api, "open")

      assert {:error, :not_dismissed} = Findings.reopen(open)

      {:ok, dismissed} = Findings.dismiss(open, "claude", "some reason")
      assert {:ok, %{status: "open", resolved_at: nil}} = Findings.reopen(dismissed)
    end
  end
end
