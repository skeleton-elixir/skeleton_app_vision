defmodule App.Repo.Migrations.RemoveCommitHashesFromFixedIn do
  use Ecto.Migration

  # Erlang/OTP advisories could store a git commit as the fixed version.
  def up do
    execute """
    UPDATE findings SET fixed_in = NULL, recommendation = NULL
    WHERE origin = 'osv' AND length(fixed_in) = 40 AND fixed_in NOT LIKE '%.%'
    """
  end

  def down, do: :ok
end
