defmodule App.Inventory.Source do
  @moduledoc """
  A registered application: name, stack and the token its libs use. Each environment the lib reports
  (`dev`, `staging`, `production`...) becomes an `App.Inventory.Project`. Only the token hash is stored.

  It optionally stores the application's **repository link**. Just the link: access to the code belongs to
  the AI (which uses its own GitHub access); skeleton-app-vision never stores credentials.
  """
  use Ecto.Schema
  use Gettext, backend: AppWeb.Gettext
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @stacks ~w(elixir react react_native python ruby)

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
    |> validate_required([:name, :stack], message: dgettext_noop("errors", "is required"))
    |> validate_inclusion(:stack, @stacks,
      message: dgettext_noop("errors", "is not a valid stack")
    )
    |> validate_length(:name, max: 100, message: max_length_message())
    |> validate_repository_url()
    |> unique_constraint(:name,
      message: dgettext_noop("errors", "an application with this name already exists")
    )
  end

  @doc "Just the repository link. Empty clears the field."
  def repository_changeset(source, attrs) do
    source
    |> cast(attrs, [:repository_url])
    |> validate_repository_url()
  end

  # https://host/path, ssh://git@host/path or git@host:path. Never user:password in the URL: the
  # field is shown on screen and returned to MCP, so it must not become a place to keep a token.
  @https ~r{^https?://[^\s/@:]+(:\d+)?/\S+$}
  @ssh ~r{^(ssh://)?git@[^\s/@:]+[:/]\S+$}

  defp validate_repository_url(changeset) do
    changeset
    |> update_change(:repository_url, &blank_to_nil/1)
    |> validate_length(:repository_url, max: 300, message: max_length_message())
    |> validate_change(:repository_url, fn :repository_url, url ->
      if Regex.match?(@https, url) or Regex.match?(@ssh, url) do
        []
      else
        [
          repository_url:
            dgettext_noop(
              "errors",
              "use the repository address, like https://github.com/skeleton-elixir/name (no username or password in the URL)"
            )
        ]
      end
    end)
  end

  defp max_length_message do
    {msgid, _plural} =
      dngettext_noop(
        "errors",
        "must be at most %{count} characters",
        "must be at most %{count} characters"
      )

    msgid
  end

  # Surrounding spaces are removed; empty (or only spaces) clears the field.
  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  @doc "Clickable repository address (turns the ssh form into https)."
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
  Repository identity (`host/org/repo`, lowercase), to find the application from the
  `git remote get-url origin` of a folder, however it is written: https, ssh, with or without `.git`,
  with or without `/tree/main/...`. `nil` if it cannot be understood.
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
