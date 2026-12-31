defmodule AppWeb.MultipleLibsTest do
  use AppWeb.ConnCase, async: true

  import App.InventoryFixtures
  import Ecto.Query
  import Phoenix.LiveViewTest

  alias App.Inventory
  alias App.Inventory.{Component, Overview}

  setup %{conn: conn} do
    {project, token} = project_fixture()

    conn =
      conn
      |> put_req_header("accept", "application/json")
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer " <> token)

    %{conn: conn, project: project}
  end

  defp server(version \\ "1.0.0") do
    %{
      "lib" => %{"name" => "skeleton_app_vision", "version" => "0.1.0"},
      "os" => %{"name" => "Alpine Linux", "release" => "3.22"},
      "runtime" => [%{"name" => "Elixir", "version" => "1.20.5"}],
      "components" => [%{"ecosystem" => "hex", "name" => "ecto", "version" => version}]
    }
  end

  defp assets(version \\ "2.0.0") do
    %{
      "lib" => %{"name" => "skeleton-app-vision-report", "version" => "0.1.0"},
      "os" => %{"name" => "Ubuntu 24.04", "release" => "noble"},
      "runtime" => [%{"name" => "Node.js", "version" => "20.0.0"}],
      "components" => [%{"ecosystem" => "npm", "name" => "swiper", "version" => version}]
    }
  end

  defp ingest(conn, payload),
    do: conn |> post(~p"/api/ingest", payload) |> json_response_any()

  defp json_response_any(conn), do: {conn.status, Phoenix.json_library().decode!(conn.resp_body)}

  defp heartbeat(conn, fingerprint),
    do: conn |> post(~p"/api/heartbeat", %{"fingerprint" => fingerprint}) |> json_response(200)

  defp current(project) do
    snapshot_id = Inventory.get_project!(project.id).current_snapshot_id
    snapshot = App.Repo.get!(App.Inventory.Snapshot, snapshot_id)

    names =
      Component
      |> where([c], c.snapshot_id == ^snapshot_id)
      |> App.Repo.all()
      |> Enum.map(&"#{&1.ecosystem}:#{&1.name}@#{&1.version}")
      |> Enum.sort()

    {snapshot, names}
  end

  test "the server says it sums reports, for CI to check before sending", %{conn: conn} do
    conn = get(conn, ~p"/up")
    assert get_resp_header(conn, "x-vision-features") == ["multiple-libs"]
  end

  test "one lib never erases what the other reported", %{conn: conn, project: project} do
    assert {201, _} = ingest(conn, server())
    assert {201, _} = ingest(conn, assets())

    {snapshot, names} = current(project)
    assert names == ["hex:ecto@1.0.0", "npm:swiper@2.0.0"]

    # System and runtime come from where the application runs, not from the build machine.
    assert snapshot.os["name"] == "Alpine Linux"
    assert Enum.map(snapshot.runtime, & &1["name"]) == ["Elixir"]

    # Sending either again changes nothing.
    assert {200, %{"status" => "unchanged"}} = ingest(conn, server())
    assert {200, %{"status" => "unchanged"}} = ingest(conn, assets())
  end

  test "a new version on one side keeps the other", %{conn: conn, project: project} do
    ingest(conn, assets())
    ingest(conn, server())
    assert {201, _} = ingest(conn, assets("2.1.0"))

    assert {_, ["hex:ecto@1.0.0", "npm:swiper@2.1.0"]} = current(project)
  end

  test "each lib's heartbeat keeps being recognized", %{conn: conn} do
    {_, %{"fingerprint" => server_fp}} = ingest(conn, server())
    {_, %{"fingerprint" => assets_fp}} = ingest(conn, assets())

    assert %{"resend" => false} = heartbeat(conn, server_fp)
    assert %{"resend" => false} = heartbeat(conn, assets_fp)
    assert %{"resend" => true} = heartbeat(conn, "unknown")
  end

  test "an environment that reported before the parts existed keeps its packages", %{
    conn: conn,
    project: project
  } do
    ingest(conn, server())
    App.Repo.delete_all(App.Inventory.Part)

    ingest(conn, assets())

    assert {_, ["hex:ecto@1.0.0", "npm:swiper@2.0.0"]} = current(project)
  end

  test "the map draws one line per ecosystem of the same application", %{
    conn: conn,
    project: project
  } do
    ingest(conn, server())
    ingest(conn, assets())

    assert [app] = Overview.apps()
    assert app.id == project.id
    assert Enum.map(app.lines, & &1.mono) == ["Ex", "JS"]
  end

  test "the panel shows the lines of one application as one group, named once", %{
    project: project
  } do
    {:ok, _} = Inventory.record_snapshot(project, server())
    {:ok, _} = Inventory.record_snapshot(project, assets())

    {:ok, view, _html} = live(build_conn(), ~p"/")

    assert has_element?(view, "#app-#{project.id} #line-#{project.id}", project.name)
    assert has_element?(view, "#app-#{project.id} #line-#{project.id}-npm", "JavaScript")
    refute has_element?(view, "#line-#{project.id}-npm", project.name)
    assert has_element?(view, "#trunk-#{project.id}")

    # The dependency list is split the same way.
    assert has_element?(view, "#itinerary-hex + ol #dep-#{project.id}-ecto")
    assert has_element?(view, "#itinerary-npm + ol #dep-#{project.id}-npm-swiper")
  end

  test "the same package name in two ecosystems is listed once in each", %{project: project} do
    same = put_in(assets(), ["components", Access.at(0), "name"], "ecto")
    {:ok, _} = Inventory.record_snapshot(project, server())
    {:ok, _} = Inventory.record_snapshot(project, same)

    {:ok, view, _html} = live(build_conn(), ~p"/")

    assert has_element?(view, "#dep-#{project.id}-ecto", "1.0.0")
    assert has_element?(view, "#dep-#{project.id}-npm-ecto", "2.0.0")
  end
end
