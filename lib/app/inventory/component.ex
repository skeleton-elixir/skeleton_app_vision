defmodule App.Inventory.Component do
  @moduledoc """
  A dependency (or OS package) of a snapshot. `via` is the path that brought it in
  when it is transitive; `loaded` says whether it was loaded at runtime
  (`nil` = the lib does not know).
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
