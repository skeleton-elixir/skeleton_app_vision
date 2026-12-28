defmodule App.Inventory.Project do
  @moduledoc """
  An environment of an application (a "line" on the map): `acme-api` in `production`, `acme-api` in
  `staging`... It is created when the lib reports a new environment with the application's token.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @environment_format ~r/^[a-z0-9][a-z0-9_.-]{0,49}$/

  schema "projects" do
    field :name, :string
    field :stack, :string
    field :environment, :string, default: "production"
    field :last_seen_at, :utc_datetime
    field :stale_notified_at, :utc_datetime
    field :notify, :boolean, default: true

    belongs_to :source, App.Inventory.Source
    belongs_to :current_snapshot, App.Inventory.Snapshot
    has_many :snapshots, App.Inventory.Snapshot

    timestamps(type: :utc_datetime)
  end

  def environment_format, do: @environment_format

  # Development environments start muted: a closed laptop is not an application that is down.
  @quiet_environments ~w(dev development test local)

  @doc "Whether a new environment should start with alerts on."
  def notify_by_default?(environment), do: environment not in @quiet_environments

  @doc "Normalizes an environment name (lowercase, trimmed). `nil` if invalid."
  def normalize_environment(nil), do: "production"

  def normalize_environment(value) when is_binary(value) do
    env = value |> String.trim() |> String.downcase()
    if Regex.match?(@environment_format, env), do: env
  end

  def normalize_environment(_), do: nil
end
