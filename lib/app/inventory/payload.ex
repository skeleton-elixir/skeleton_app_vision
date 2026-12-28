defmodule App.Inventory.Payload do
  @moduledoc """
  Validates and normalizes the JSON the libs send on startup. Nothing coming from the client
  enters the database without passing through here: types, sizes and counts are limited.
  """
  use Gettext, backend: AppWeb.Gettext
  import Ecto.Changeset

  @max_components 5_000
  @max_runtime 20
  @max_via 20

  @doc "Returns the normalized `{:ok, payload}` or `{:error, %{field => [messages]}}`."
  def parse(params) when is_map(params) do
    types = %{
      started_at: :utc_datetime,
      lib: :map,
      git_sha: :string,
      os: :map,
      runtime: {:array, :map},
      components: {:array, :map}
    }

    changeset =
      {%{}, types}
      |> cast(params, Map.keys(types))
      |> validate_required([:os, :components])
      |> validate_length(:components, max: @max_components)
      |> validate_length(:runtime, max: @max_runtime)

    with {:ok, data} <- apply_action(changeset, :insert) |> changeset_errors(),
         {:ok, os} <- os(data.os),
         {:ok, runtime} <- list(Map.get(data, :runtime, []), :runtime, &runtime_item/1),
         {:ok, components} <- list(data.components, :components, &component/1),
         {:ok, lib} <- lib(Map.get(data, :lib)),
         {:ok, environment} <- environment(Map.get(params, "environment")) do
      {:ok,
       %{
         started_at: Map.get(data, :started_at),
         git_sha: git_sha(Map.get(data, :git_sha)),
         environment: environment,
         lib: lib,
         os: os,
         runtime: runtime,
         components: Enum.uniq_by(components, &{&1.ecosystem, &1.name, &1.version})
       }}
    end
  end

  def parse(_), do: {:error, %{payload: [gettext("must be a JSON object")]}}

  # The commit is optional and not worth rejecting a whole inventory: if malformed, it is ignored.
  defp git_sha(value) when is_binary(value) do
    sha = value |> String.trim() |> String.downcase()
    if Regex.match?(~r/^[0-9a-f]{7,64}$/, sha), do: sha
  end

  defp git_sha(_), do: nil

  defp changeset_errors({:ok, data}), do: {:ok, data}

  defp changeset_errors({:error, changeset}) do
    {:error,
     Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
       Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
         opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
       end)
     end)}
  end

  defp os(%{"name" => _} = os) do
    with {:ok, name} <- string(os, "name", 100) do
      {:ok,
       %{
         "name" => name,
         "release" => optional_string(os, "release", 100),
         "kernel" => optional_string(os, "kernel", 100),
         "id" => optional_string(os, "id", 30),
         "version_id" => optional_string(os, "version_id", 30)
       }}
    else
      {:error, msg} -> {:error, %{os: [msg]}}
    end
  end

  defp os(_), do: {:error, %{os: [gettext("requires \"name\"")]}}

  # Absent = "production". Present but invalid is an error (it does not silently become "production").
  defp environment(nil), do: {:ok, "production"}

  defp environment(value) do
    case App.Inventory.Project.normalize_environment(value) do
      nil ->
        {:error,
         %{environment: [gettext("invalid: use lowercase letters, numbers, - _ . (up to 50)")]}}

      env ->
        {:ok, env}
    end
  end

  defp lib(nil), do: {:ok, %{"name" => nil, "version" => nil}}

  defp lib(%{} = lib),
    do:
      {:ok,
       %{
         "name" => optional_string(lib, "name", 100),
         "version" => optional_string(lib, "version", 50)
       }}

  defp runtime_item(item) do
    with {:ok, name} <- string(item, "name", 100),
         {:ok, version} <- string(item, "version", 100) do
      {:ok, %{"name" => name, "version" => version}}
    end
  end

  defp component(item) do
    with {:ok, ecosystem} <- ecosystem(item),
         {:ok, name} <- package_name(item),
         {:ok, version} <- string(item, "version", 100),
         {:ok, via} <- via(item) do
      {:ok,
       %{
         ecosystem: ecosystem,
         name: name,
         version: version,
         direct: Map.get(item, "direct", true) != false,
         via: via,
         loaded: if(is_boolean(item["loaded"]), do: item["loaded"])
       }}
    end
  end

  defp package_name(item) do
    with {:ok, name} <- string(item, "name", 200) do
      if Regex.match?(~r/\A[^\s\x00-\x1f]+\z/u, name),
        do: {:ok, name},
        else: {:error, gettext("name cannot contain spaces or line breaks")}
    end
  end

  defp ecosystem(item) do
    case item["ecosystem"] do
      eco when is_binary(eco) ->
        if Regex.match?(~r/^[a-z0-9_-]{1,30}$/, eco),
          do: {:ok, eco},
          else: {:error, gettext("invalid ecosystem")}

      _ ->
        {:error, gettext("ecosystem is required")}
    end
  end

  defp via(item) do
    case Map.get(item, "via", []) do
      list when is_list(list) and length(list) <= @max_via ->
        if Enum.all?(list, &(is_binary(&1) and byte_size(&1) <= 200)),
          do: {:ok, list},
          else: {:error, gettext("via must be a list of strings")}

      _ ->
        {:error, gettext("via must be a list of strings")}
    end
  end

  defp list(items, field, fun) do
    items
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {item, i}, {:ok, acc} ->
      case fun.(item) do
        {:ok, value} ->
          {:cont, {:ok, [value | acc]}}

        {:error, msg} ->
          {:halt,
           {:error, %{field => [gettext("item %{index}: %{message}", index: i, message: msg)]}}}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      error -> error
    end
  end

  defp string(map, key, max) do
    case map[key] do
      value when is_binary(value) and value != "" ->
        if byte_size(value) <= max,
          do: {:ok, value},
          else: {:error, gettext("%{field} is too long", field: key)}

      _ ->
        {:error, gettext("%{field} is required", field: key)}
    end
  end

  defp optional_string(map, key, max) do
    case map[key] do
      value when is_binary(value) and byte_size(value) <= max -> value
      _ -> nil
    end
  end
end
