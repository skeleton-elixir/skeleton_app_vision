defmodule App.Repo.Migrations.AddPropagationToFindings do
  use Ecto.Migration

  def change do
    alter table(:findings) do
      # "agent": recorded by an AI on this application. "propagated": skeleton-app-vision found the same
      # vulnerable package here, starting from another application's finding.
      add :origin, :string, null: false, default: "agent"

      # "confirmed": an AI looked at this application. "exact": propagated, same version. "probable": propagated,
      # version between the analysed one and the fixed one (needs confirmation).
      add :confidence, :string, null: false, default: "confirmed"
      add :propagated_from, :string

      # First affected version (optional). With it, "probable" propagation is a range, not a guess.
      add :affected_from, :string
    end

    create index(:findings, [:origin, :status])
  end
end
