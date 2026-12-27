defmodule App.Agents do
  @moduledoc "Credenciais dos agentes externos que consultam o inventário via MCP."
  import Ecto.Query

  alias App.Agents.AgentToken
  alias App.Repo

  @prefix "avm_"

  @doc "Cria um token e devolve `{:ok, agent_token, token_em_texto_puro}`. O texto puro só existe aqui."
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

  @doc "Autentica um token. Devolve o `AgentToken` (e registra o uso) ou `nil` se não existe ou foi revogado."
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
  Gera um token novo para o acesso (o antigo deixa de valer na hora). Só para acesso não revogado.
  Devolve `{:ok, agent_token, token}`; o texto puro só existe aqui.
  """
  def rotate_token(%AgentToken{revoked_at: nil} = agent_token) do
    token = new_token()

    {:ok, agent_token} =
      agent_token
      |> Ecto.Changeset.change(
        token_hash: hash(token),
        token_prefix: String.slice(token, 0, 8),
        # Gerar na mão transforma o acesso em um token fixo.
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

  def list_tokens, do: AgentToken |> order_by(:name) |> Repo.all()

  defp hash(token), do: :crypto.hash(:sha256, token) |> Base.encode16(case: :lower)
end
