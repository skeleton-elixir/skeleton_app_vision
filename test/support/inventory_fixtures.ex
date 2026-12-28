defmodule App.InventoryFixtures do
  @moduledoc "Test helpers for the inventory."

  alias App.Inventory

  @doc """
  Registers an application and its environment. Returns `{project, token}`: the token belongs to the application
  (works for any environment).
  """
  def project_fixture(attrs \\ %{}) do
    attrs = Enum.into(attrs, %{name: "acme-api", stack: "elixir", environment: "production"})
    {:ok, source, token} = Inventory.create_source(%{name: attrs.name, stack: attrs.stack})
    {:ok, project} = Inventory.ensure_project(source, attrs.environment)
    {project, token}
  end

  @doc "Another environment of the same application as `project`."
  def environment_fixture(%App.Inventory.Project{} = project, environment) do
    source = App.Repo.get!(App.Inventory.Source, project.source_id)
    {:ok, other} = Inventory.ensure_project(source, environment)
    other
  end

  def valid_payload(overrides \\ %{}) do
    Map.merge(
      %{
        "started_at" => "2026-11-30T20:00:00Z",
        "lib" => %{"name" => "skeleton_app_vision", "version" => "0.1.0"},
        "os" => %{
          "name" => "Debian GNU/Linux 12",
          "release" => "bookworm",
          "kernel" => "6.1.0-25"
        },
        "runtime" => [
          %{"name" => "Elixir", "version" => "1.17.3"},
          %{"name" => "Erlang/OTP", "version" => "27.1"}
        ],
        "components" => [
          %{
            "ecosystem" => "hex",
            "name" => "phoenix",
            "version" => "1.7.14",
            "direct" => true,
            "loaded" => true
          },
          %{
            "ecosystem" => "hex",
            "name" => "plug",
            "version" => "1.16.0",
            "direct" => false,
            "via" => ["phoenix"]
          },
          %{
            "ecosystem" => "debian",
            "name" => "openssl",
            "version" => "3.0.15",
            "direct" => false
          }
        ]
      },
      overrides
    )
  end
end
