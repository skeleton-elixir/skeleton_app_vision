defmodule Skeleton.AppVision.MixProject do
  use Mix.Project

  @version "0.1.0"

  def project do
    [
      app: :skeleton_app_vision,
      version: @version,
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description:
        "Envia ao skeleton-app-vision o inventário (dependências, runtime, SO) quando a aplicação sobe."
    ]
  end

  def application do
    [extra_applications: [:logger, :crypto], mod: {Skeleton.AppVision.Application, []}]
  end

  defp deps do
    [
      {:req, "~> 0.5"},
      {:jason, "~> 1.4"},
      {:plug, "~> 1.0", only: :test}
    ]
  end
end
