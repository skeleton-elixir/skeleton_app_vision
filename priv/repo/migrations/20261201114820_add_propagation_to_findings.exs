defmodule App.Repo.Migrations.AddPropagationToFindings do
  use Ecto.Migration

  def change do
    alter table(:findings) do
      # "agent": gravado por uma IA nesta aplicação. "propagated": o skeleton-app-vision achou o mesmo pacote
      # vulnerável aqui, a partir de um achado de outra aplicação.
      add :origin, :string, null: false, default: "agent"

      # "confirmed": uma IA viu esta aplicação. "exact": propagado, mesma versão. "probable": propagado,
      # versão entre a analisada e a corrigida (precisa de confirmação).
      add :confidence, :string, null: false, default: "confirmed"
      add :propagated_from, :string

      # Primeira versão afetada (opcional). Com ela, a propagação "provável" é uma faixa, não um palpite.
      add :affected_from, :string
    end

    create index(:findings, [:origin, :status])
  end
end
