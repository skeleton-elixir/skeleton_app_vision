defmodule App.Inventory.Snapshot do
  @moduledoc """
  Retrato do que uma aplicação estava rodando quando subiu. Um novo snapshot só
  existe quando o inventário muda (o `fingerprint` é diferente).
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
