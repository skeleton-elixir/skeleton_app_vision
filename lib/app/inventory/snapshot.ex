defmodule App.Inventory.Snapshot do
  @moduledoc """
  A picture of what an application was running when it was deployed. A new snapshot only
  exists when the inventory changes (the `fingerprint` is different).
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "snapshots" do
    field :fingerprint, :string
    field :lib_name, :string
    field :lib_version, :string
    field :started_at, :utc_datetime
    field :received_at, :utc_datetime
    field :os, :map, default: %{}
    field :runtime, {:array, :map}, default: []
    field :git_sha, :string

    belongs_to :project, App.Inventory.Project
    has_many :components, App.Inventory.Component

    timestamps(type: :utc_datetime)
  end
end
