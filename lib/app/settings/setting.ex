defmodule App.Settings.Setting do
  @moduledoc "A skeleton-app-vision setting (key and value), editable on the Settings screen."
  use Ecto.Schema

  @primary_key {:key, :string, autogenerate: false}
  schema "settings" do
    field :value, :string
  end
end
