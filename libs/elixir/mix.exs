defmodule Skeleton.AppVision.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/skeleton-elixir/skeleton_app_vision"

  def project do
    [
      app: :skeleton_app_vision,
      version: @version,
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description:
        "Sends the inventory (dependencies, runtime, OS) to skeleton-app-vision when the application boots.",
      package: package(),
      docs: docs(),
      source_url: @source_url
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib mix.exs .formatter.exs LICENSE README.md README.pt-BR.md CHANGELOG.md
                CHANGELOG.pt-BR.md)
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: ["README.md", "README.pt-BR.md", "CHANGELOG.md", "CHANGELOG.pt-BR.md", "LICENSE"]
    ]
  end

  def application do
    [extra_applications: [:logger, :crypto], mod: {Skeleton.AppVision.Application, []}]
  end

  defp deps do
    [
      {:req, "~> 0.5"},
      {:jason, "~> 1.4"},
      {:plug, "~> 1.0", only: :test},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false}
    ]
  end
end
