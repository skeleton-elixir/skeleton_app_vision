defmodule App.Inventory.Parts do
  @moduledoc """
  One application may be reported by more than one lib (a Phoenix app has Hex packages and also npm
  packages in `assets/`). Each lib's last report is a "part", and the inventory of the environment is
  the sum of the parts, so one report never erases what another lib said.

  Build-time libs run on the CI machine, so their operating system and runtime only count when no
  other lib reports the environment.
  """
  import Ecto.Query

  alias App.Inventory.{Component, Fingerprint, Part, Snapshot}
  alias App.Repo

  @build_libs ~w(skeleton-app-vision-report)
  @component_keys ~w(ecosystem name version direct via loaded)a

  @doc """
  Stores `payload` as the part of its lib and returns `{inventory, fingerprint_of_the_part}`.
  With a single part the inventory is the payload itself.
  """
  def merge(project, payload) do
    seed(project)

    lib = payload.lib["name"] || ""
    fingerprint = Fingerprint.compute(payload)

    Repo.insert!(
      %Part{project_id: project.id, lib: lib, fingerprint: fingerprint, data: data(payload)},
      on_conflict: {:replace, [:fingerprint, :data, :updated_at]},
      conflict_target: [:project_id, :lib]
    )

    others =
      Part
      |> where([p], p.project_id == ^project.id and p.lib != ^lib)
      |> order_by([p], asc: p.lib)
      |> Repo.all()
      |> Enum.map(&load/1)

    {sum(payload, others), fingerprint}
  end

  @doc "Whether some lib of this environment last reported `fingerprint`."
  def known?(project, fingerprint) do
    Repo.exists?(
      from p in Part, where: p.project_id == ^project.id and p.fingerprint == ^fingerprint
    )
  end

  # Environments that reported before parts existed: their current inventory is the first part.
  defp seed(project) do
    with false <- Repo.exists?(from p in Part, where: p.project_id == ^project.id),
         id when is_binary(id) <- project.current_snapshot_id,
         %Snapshot{lib_name: lib} = snapshot when is_binary(lib) <- Repo.get(Snapshot, id) do
      components =
        Repo.all(from c in Component, where: c.snapshot_id == ^id)
        |> Enum.map(&Map.take(&1, @component_keys))

      payload = %{
        lib: %{"name" => lib, "version" => snapshot.lib_version},
        os: snapshot.os,
        runtime: snapshot.runtime || [],
        git_sha: snapshot.git_sha,
        components: components
      }

      Repo.insert!(%Part{
        project_id: project.id,
        lib: lib,
        fingerprint: snapshot.fingerprint,
        data: data(payload)
      })
    end
  end

  defp data(payload) do
    %{
      "lib" => payload.lib,
      "os" => payload.os,
      "runtime" => payload.runtime,
      "git_sha" => payload.git_sha,
      "components" =>
        Enum.map(payload.components, fn c ->
          Map.new(@component_keys, &{Atom.to_string(&1), Map.get(c, &1)})
        end)
    }
  end

  defp load(%Part{data: data}) do
    %{
      lib: data["lib"],
      os: data["os"],
      runtime: data["runtime"],
      git_sha: data["git_sha"],
      components:
        Enum.map(data["components"], fn c ->
          Map.new(@component_keys, &{&1, c[Atom.to_string(&1)]})
        end)
    }
  end

  defp sum(payload, []), do: payload

  defp sum(payload, others) do
    all = [payload | others]

    {build, server} =
      all
      |> Enum.sort_by(&(&1.lib["name"] || ""))
      |> Enum.split_with(&(&1.lib["name"] in @build_libs))

    hosts = if server == [], do: build, else: server
    main = hd(hosts)

    %{
      payload
      | lib: main.lib,
        os: main.os,
        runtime: hosts |> Enum.flat_map(& &1.runtime) |> Enum.uniq_by(& &1["name"]),
        git_sha: Enum.find_value(all, & &1.git_sha),
        components:
          all
          |> Enum.flat_map(& &1.components)
          |> Enum.uniq_by(&{&1.ecosystem, &1.name, &1.version})
    }
  end
end
