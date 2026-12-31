defmodule AppWeb.HistoryAndReportTest do
  use AppWeb.ConnCase, async: false

  import App.InventoryFixtures
  import Phoenix.LiveViewTest

  alias App.Inventory

  setup do
    {project, _} = project_fixture()

    for version <- ~w(1.0.0 1.0.1) do
      components = [%{"ecosystem" => "hex", "name" => "plug", "version" => version}]

      {:ok, _} =
        Inventory.record_snapshot(
          Inventory.get_project!(project.id),
          valid_payload(%{"components" => components})
        )
    end

    %{project: project}
  end

  test "history shows the change and the previous state", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/history")

    assert html =~ "Updated"
    html = view |> element("button", "See how it was before") |> render_click()
    assert html =~ "1.0.0"
  end

  test "an old version can be deleted", %{conn: conn, project: project} do
    {:ok, view, _} = live(conn, ~p"/history")

    html = view |> element("button", "Delete") |> render_click()

    assert html =~ "Version deleted."
    assert [%{current?: true}] = App.Inventory.History.list(project.id)
  end

  test "the report is printable", %{conn: conn, project: project} do
    html = conn |> get(~p"/findings/report?#{[app: project.id]}") |> html_response(200)

    assert html =~ "Save as PDF"
    assert html =~ project.name
  end
end
