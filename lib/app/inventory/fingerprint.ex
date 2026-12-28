defmodule App.Inventory.Fingerprint do
  @moduledoc """
  Fingerprint of the inventory: changes if (and only if) the OS, the runtime or
  some version changes. Computed on the server, so it does not depend on each lib.
  """

  def compute(%{os: os, runtime: runtime, components: components}) do
    lines =
      ["os:#{os["name"]}|#{os["release"]}|#{os["kernel"]}"] ++
        Enum.map(runtime, &"rt:#{&1["name"]}@#{&1["version"]}") ++
        Enum.map(components, &"#{&1.ecosystem}:#{&1.name}@#{&1.version}")

    :crypto.hash(:sha256, lines |> Enum.sort() |> Enum.join("\n"))
    |> Base.encode16(case: :lower)
  end
end
