defmodule MDEx.CLI.MixProject do
  use Mix.Project

  @version "0.1.0"

  def project do
    [
      app: :mdex_cli,
      version: @version,
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      releases: [mdex: [include_executables_for: [:unix]]]
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp deps do
    [
      {:mdex, "~> 0.14.9"},
      {:mdex_native, "~> 0.3", override: true},
      {:toml, "~> 0.7"},
      {:yaml_elixir, "~> 2.11"}
    ]
  end
end
