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
  Registers an application and prints the lib token (shown only now). The environment (dev, staging,
  production...) comes from the lib itself: one token works for every environment of the application.

      bin/app eval 'App.Release.create_application("my-app", "elixir")'
  """
  def create_application(name, stack \\ "elixir") do
    with_repo(fn ->
      case App.Inventory.create_source(%{name: name, stack: stack}) do
        {:ok, source, token} ->
          IO.puts("Application created: #{source.name} (#{source.stack})")
          IO.puts("Lib token (save it now, it will not be shown again):\n\n    #{token}\n")

        {:error, changeset} ->
          IO.puts("Could not create: #{inspect(changeset.errors)}")
      end
    end)
  end

  @doc """
  Creates the token of an external MCP agent and prints it (shown only now).

      bin/app eval 'App.Release.create_agent("Claude")'
  """
  def create_agent(name) do
    with_repo(fn ->
      case App.Agents.create_token(%{name: name}) do
        {:ok, agent, token} ->
          IO.puts("Agent created: #{agent.name}")
          IO.puts("Token (save it now, it will not be shown again):\n\n    #{token}\n")

        {:error, changeset} ->
          IO.puts("Could not create: #{inspect(changeset.errors)}")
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
