defmodule App.Inventory.Part do
  @moduledoc "The last report one lib sent for an environment."
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "inventory_parts" do
    field :lib, :string
    field :fingerprint, :string
    field :data, :map

    belongs_to :project, App.Inventory.Project

    timestamps(type: :utc_datetime)
  end
end
