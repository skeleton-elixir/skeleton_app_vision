defmodule App.Inventory.Component do
  @moduledoc """
  Uma dependência (ou pacote do SO) de um snapshot. `via` é o caminho que a
  trouxe quando é transitiva; `loaded` diz se estava carregada em runtime
  (`nil` = a lib não sabe).
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "components" do
    field :ecosystem, :string
    field :name, :string
    field :version, :string
    field :direct, :boolean, default: true
    field :via, {:array, :string}, default: []
    field :loaded, :boolean

    belongs_to :snapshot, App.Inventory.Snapshot
  end
end
