defmodule App.Inventory.Source do
  @moduledoc """
  Uma aplicação cadastrada: nome, stack e o token que as libs dela usam. Cada ambiente que a lib reporta
  (`dev`, `staging`, `production`...) vira um `App.Inventory.Project`. Só o hash do token é guardado.

  Opcionalmente guarda o **link do repositório** da aplicação. É só o link: o acesso ao código é da IA
  (que usa o próprio acesso ao GitHub); o skeleton-app-vision nunca guarda credenciais.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @stacks ~w(elixir react react_native)

  schema "sources" do
    field :name, :string
    field :stack, :string
    field :token_hash, :string
    field :token_prefix, :string
    field :repository_url, :string

    has_many :projects, App.Inventory.Project

    timestamps(type: :utc_datetime)
  end

  def stacks, do: @stacks

  def changeset(source, attrs) do
    source
    |> cast(attrs, [:name, :stack, :repository_url])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name, :stack], message: "obrigatório")
    |> validate_inclusion(:stack, @stacks, message: "stack inválida")
    |> validate_length(:name, max: 100, message: "no máximo 100 caracteres")
    |> validate_repository_url()
    |> unique_constraint(:name, message: "já existe uma aplicação com esse nome")
  end

  @doc "Só o link do repositório. Vazio limpa o campo."
  def repository_changeset(source, attrs) do
    source
    |> cast(attrs, [:repository_url])
    |> validate_repository_url()
  end

  # https://host/caminho, ssh://git@host/caminho ou git@host:caminho. Nunca usuário:senha na URL: o
  # campo é exibido na tela e devolvido ao MCP, então não pode virar um lugar para guardar token.
  @https ~r{^https?://[^\s/@:]+(:\d+)?/\S+$}
  @ssh ~r{^(ssh://)?git@[^\s/@:]+[:/]\S+$}

  defp validate_repository_url(changeset) do
    changeset
    |> update_change(:repository_url, &blank_to_nil/1)
    |> validate_length(:repository_url, max: 300, message: "no máximo 300 caracteres")
    |> validate_change(:repository_url, fn :repository_url, url ->
      if Regex.match?(@https, url) or Regex.match?(@ssh, url) do
        []
      else
        [
          repository_url:
            "use o endereço do repositório, como https://github.com/skeleton-elixir/nome (sem usuário e senha na URL)"
        ]
      end
    end)
  end

  # Espaços nas pontas saem; vazio (ou só espaços) limpa o campo.
  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  @doc "Endereço clicável do repositório (converte o formato ssh em https)."
  def repository_href(nil), do: nil

  def repository_href(url) do
    cond do
      String.starts_with?(url, ["http://", "https://"]) ->
        url

      match = Regex.run(~r{^(?:ssh://)?git@([^/:]+)[:/](.+?)(?:\.git)?$}, url) ->
        [_, host, path] = match
        "https://#{host}/#{path}"

      true ->
        nil
    end
  end

  @doc """
  Identidade do repositório (`host/org/repo`, em minúsculas), para achar a aplicação a partir do
  `git remote get-url origin` de uma pasta, em qualquer forma de escrita: https, ssh, com ou sem `.git`,
  com ou sem `/tree/main/...`. `nil` se não der para entender.
  """
  def repository_key(nil), do: nil

  def repository_key(url) when is_binary(url) do
    text = url |> String.trim() |> String.downcase()

    parts =
      cond do
        m = Regex.run(~r{^(?:https?|ssh)://(?:[^@/]+@)?([^/:]+)(?::\d+)?/(.+)$}, text) -> tl(m)
        m = Regex.run(~r{^git@([^/:]+)[:/](.+)$}, text) -> tl(m)
        true -> nil
      end

    with [host, path] <- parts,
         [org, repo | _] <- String.split(path, "/", trim: true) do
      "#{host}/#{org}/#{String.replace_suffix(repo, ".git", "")}"
    else
      _ -> nil
    end
  end

  def repository_key(_), do: nil
end
