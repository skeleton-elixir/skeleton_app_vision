defmodule Mix.Tasks.Vision.Project.Create do
  @shortdoc "Registers an application and prints the lib token"
  @moduledoc """
  Registers an application and prints the token its lib uses to send data. The environment
  (dev, staging, production...) comes from the lib itself; one token works for every environment.
  The token is shown only now; the database keeps only the hash.

      mix vision.project.create acme-api --stack elixir

  Stacks: elixir, react, react_native, python, ruby.
  """
  use Mix.Task

  @requirements ["app.start"]

  @impl true
  def run(args) do
    {opts, [name | _], _} = OptionParser.parse(args, strict: [stack: :string])

    case App.Inventory.create_source(%{name: name, stack: opts[:stack] || "elixir"}) do
      {:ok, source, token} ->
        Mix.shell().info("""
        Application created: #{source.name} (#{source.stack})

        Lib token (save it now, it will not be shown again):

            #{token}
        """)

      {:error, changeset} ->
        Mix.raise("Could not create: #{inspect(changeset.errors)}")
    end
  end
end
