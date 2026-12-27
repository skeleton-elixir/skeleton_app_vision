defmodule App.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.
  """
  @app :app

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  @doc """
  Cadastra uma aplicação e imprime o token da lib (aparece só agora). O ambiente (dev, staging,
  production...) vem da própria lib: um token serve para todos os ambientes da aplicação.

      bin/app eval 'App.Release.create_application("minha-app", "elixir")'
  """
  def create_application(name, stack \\ "elixir") do
    with_repo(fn ->
      case App.Inventory.create_source(%{name: name, stack: stack}) do
        {:ok, source, token} ->
          IO.puts("Aplicação criada: #{source.name} (#{source.stack})")
          IO.puts("Token da lib (guarde agora, não será mostrado de novo):\n\n    #{token}\n")

        {:error, changeset} ->
          IO.puts("Não foi possível criar: #{inspect(changeset.errors)}")
      end
    end)
  end

  @doc """
  Cria o token de um agente externo para o MCP e o imprime (aparece só agora).

      bin/app eval 'App.Release.create_agent("Claude")'
  """
  def create_agent(name) do
    with_repo(fn ->
      case App.Agents.create_token(%{name: name}) do
        {:ok, agent, token} ->
          IO.puts("Agente criado: #{agent.name}")
          IO.puts("Token (guarde agora, não será mostrado de novo):\n\n    #{token}\n")

        {:error, changeset} ->
          IO.puts("Não foi possível criar: #{inspect(changeset.errors)}")
      end
    end)
  end

  defp with_repo(fun) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(App.Repo, fn _repo -> fun.() end)
    :ok
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end
