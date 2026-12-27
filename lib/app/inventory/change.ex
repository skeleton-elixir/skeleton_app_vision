defmodule App.Inventory.Change do
  @moduledoc "One moment when the inventory of an environment changed, with the state before and after."
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "inventory_changes" do
    field :changed_at, :utc_datetime

    belongs_to :project, App.Inventory.Project
    belongs_to :snapshot, App.Inventory.Snapshot
    belongs_to :previous_snapshot, App.Inventory.Snapshot
  end
end
