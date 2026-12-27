defmodule App.Inventory.Project do
  @moduledoc """
  Um ambiente de uma aplicação (uma "linha" do mapa): `acme-api` em `production`, `acme-api` em
  `staging`... Nasce sozinho quando a lib reporta um ambiente novo com o token da aplicação.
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

  # Ambientes de desenvolvimento nascem silenciados: o notebook fechado não é uma aplicação fora do ar.
  @quiet_environments ~w(dev development test local)

  @doc "Se um ambiente novo deve nascer com os avisos ligados."
  def notify_by_default?(environment), do: environment not in @quiet_environments

  @doc "Normaliza o nome de um ambiente (minúsculas, sem espaços nas pontas). `nil` se for inválido."
  def normalize_environment(nil), do: "production"

  def normalize_environment(value) when is_binary(value) do
    env = value |> String.trim() |> String.downcase()
    if Regex.match?(@environment_format, env), do: env
  end

  def normalize_environment(_), do: nil
end
