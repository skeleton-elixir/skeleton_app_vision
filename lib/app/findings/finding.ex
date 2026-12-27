defmodule App.Findings.Finding do
  @moduledoc """
  Um achado reportado por um agente externo sobre uma aplicação (ex.: "plug 1.16.0
  tem a CVE-X, corrigida na 1.16.2"). O status é do servidor: `open`, `resolved`
  (o inventário mostrou que foi corrigido) ou `dismissed` (o agente descartou, com motivo).
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @severities ~w(critical high medium low info)
  @reachabilities ~w(reachable unreachable unknown)

  schema "findings" do
    field :key, :string
    field :reported_by, :string
    field :advisory_id, :string
    field :aliases, {:array, :string}, default: []
    field :package, :string
    field :ecosystem, :string
    field :installed_version, :string
    field :current_version, :string
    field :fixed_in, :string
    field :severity, :string
    field :title, :string
    field :detail, :string
    field :recommendation, :string
    field :solution, :string
    field :solution_by, :string
    field :solution_at, :utc_datetime
    field :reachability, :string
    field :evidence, :string
    field :status, :string, default: "open"
    field :origin, :string, default: "agent"
    field :confidence, :string, default: "confirmed"
    field :propagated_from, :string
    field :affected_from, :string
    field :resolution, :string
    field :resolution_note, :string
    field :resolved_at, :utc_datetime_usec
    field :resolved_snapshot_id, :binary_id
    field :first_reported_at, :utc_datetime_usec
    field :last_reported_at, :utc_datetime_usec
    field :report_count, :integer, default: 1

    field :project_label, :string, virtual: true
    field :how_to_fix, :map, virtual: true

    belongs_to :project, App.Inventory.Project

    timestamps(type: :utc_datetime)
  end

  def severities, do: @severities
  def reachabilities, do: @reachabilities
end
