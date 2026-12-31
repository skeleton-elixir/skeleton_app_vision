defmodule App.Agents do
  @moduledoc "Credentials of the external agents that query the inventory over MCP."
  import Ecto.Query

  alias App.Agents.AgentToken
  alias App.Repo

  @prefix "avm_"

  @doc "Creates a token and returns `{:ok, agent_token, plain_text_token}`. The plain text only exists here."
  def create_token(attrs) do
    token = new_token()

    changeset =
      %AgentToken{}
      |> AgentToken.changeset(attrs)
      |> Ecto.Changeset.change(token_hash: hash(token), token_prefix: String.slice(token, 0, 8))

    case Repo.insert(changeset) do
      {:ok, agent_token} -> {:ok, agent_token, token}
      {:error, changeset} -> {:error, changeset}
    end
  end

  @doc "Authenticates a token. Returns the `AgentToken` (and records the use) or `nil` if unknown or revoked."
  def authenticate(token) when is_binary(token) do
    case Repo.get_by(AgentToken, token_hash: hash(token)) do
      %AgentToken{revoked_at: nil} = agent_token ->
        now = DateTime.utc_now() |> DateTime.truncate(:second)

        if is_nil(agent_token.expires_at) or DateTime.compare(agent_token.expires_at, now) == :gt,
          do: agent_token |> Ecto.Changeset.change(last_used_at: now) |> Repo.update!()

      _ ->
        nil
    end
  end

  def authenticate(_), do: nil

  @doc """
  Generates a new token for the access (the old one stops working immediately). Only for non-revoked accesses.
  Returns `{:ok, agent_token, token}`; the plain text only exists here.
  """
  def rotate_token(%AgentToken{revoked_at: nil} = agent_token) do
    token = new_token()

    {:ok, agent_token} =
      agent_token
      |> Ecto.Changeset.change(
        token_hash: hash(token),
        token_prefix: String.slice(token, 0, 8),
        # Generating by hand turns the access into a fixed token.
        expires_at: nil,
        refresh_hash: nil,
        previous_refresh_hash: nil
      )
      |> Repo.update()

    {:ok, agent_token, token}
  end

  defp new_token, do: @prefix <> Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)

  def revoke(%AgentToken{} = agent_token) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    agent_token |> Ecto.Changeset.change(revoked_at: now) |> Repo.update()
  end

  def change_token(%AgentToken{} = agent_token \\ %AgentToken{}, attrs \\ %{}),
    do: AgentToken.changeset(agent_token, attrs)

  def get_token!(id), do: Repo.get!(AgentToken, id)

  @doc "Whether some AI has already used its access (and was not revoked)."
  def connected?, do: Enum.any?(list_tokens(), &(&1.last_used_at && is_nil(&1.revoked_at)))

  def list_tokens, do: AgentToken |> order_by(:name) |> Repo.all()

  defp hash(token), do: :crypto.hash(:sha256, token) |> Base.encode16(case: :lower)
end
