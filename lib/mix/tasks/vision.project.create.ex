defmodule Mix.Tasks.Vision.Project.Create do
  @shortdoc "Cadastra uma aplicação e imprime o token da lib"
  @moduledoc """
  Cadastra uma aplicação e imprime o token que a lib dela usa para enviar dados. O ambiente
  (dev, staging, production...) vem da própria lib; um token serve para todos os ambientes.
  O token só aparece agora; no banco fica apenas o hash.

      mix vision.project.create acme-api --stack elixir

  Stacks: elixir, react, react_native.
  """
  use Mix.Task

  @requirements ["app.start"]

  @impl true
  def run(args) do
    {opts, [name | _], _} = OptionParser.parse(args, strict: [stack: :string])

    case App.Inventory.create_source(%{name: name, stack: opts[:stack] || "elixir"}) do
      {:ok, source, token} ->
        Mix.shell().info("""
        Aplicação criada: #{source.name} (#{source.stack})

        Token da lib (guarde agora, não será mostrado de novo):

            #{token}
        """)

      {:error, changeset} ->
        Mix.raise("Não foi possível criar: #{inspect(changeset.errors)}")
    end
  end
end
