defmodule App.Inventory.Fingerprint do
  @moduledoc """
  Impressão digital do inventário: muda se (e só se) mudar o SO, o runtime ou
  alguma versão. Calculada no servidor, para não depender de cada lib.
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
