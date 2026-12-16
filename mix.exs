defmodule Plumbline.MixProject do
  use Mix.Project

  def project do
    [
      app: :plumbline,
      version: "0.5.0",
      elixir: "~> 1.20",
      dialyzer: [plt_add_apps: [:mix, :ex_unit, :doctor, :decimal, :credo]],
      deps: deps()
    ]
  end

  def application, do: [extra_applications: [:tools]]

  defp deps do
    [
      {:credo, "~> 1.7", runtime: false},
      {:dialyxir, "~> 1.4", runtime: false},
      {:doctor, "~> 0.23.0", runtime: false},
      # Replay saved rounds locally without adding Tune to consumer projects.
      {:tune, "~> 0.5.1", only: [:dev, :test], runtime: false},
      # Exercise every supported Credo package during Plumbline development.
      {:credo_contrib, "~> 0.4.0", only: [:dev, :test], runtime: false},
      {:credo_naming, "~> 2.1.0", only: [:dev, :test], runtime: false},
      {:ex_slop, "~> 0.4.5", only: [:dev, :test], runtime: false},
      {:jump_credo_checks, "~> 0.7.1", only: [:dev, :test], runtime: false},
      {:lex_credo, "~> 0.5.0", only: [:dev, :test], runtime: false},
      {:oeditus_credo, "~> 0.12.1", only: [:dev, :test], runtime: false}
    ]
  end
end
