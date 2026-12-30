defmodule Plumbline.MixProject do
  use Mix.Project

  @version "1.0.0-rc.4"
  @source_url "https://github.com/agentjido/plumbline"

  def project do
    [
      app: :plumbline,
      name: "Plumbline",
      version: @version,
      elixir: "~> 1.18",
      description:
        "Measure Elixir code quality and verify public APIs and behavior against a project standard.",
      source_url: @source_url,
      package: [
        licenses: ["Apache-2.0"],
        maintainers: ["Mike Hostetler"],
        links: %{
          "GitHub" => @source_url,
          "Documentation" => "https://hexdocs.pm/plumbline",
          "Changelog" => "https://hexdocs.pm/plumbline/changelog.html",
          "Issues" => "#{@source_url}/issues"
        },
        files:
          ~w(lib skills/plumbline/SKILL.md guides docs/credo.md docs/quality-ladder.md mix.exs .formatter.exs README.md usage-rules.md LICENSE LICENSES/Covenant-MIT.txt CHANGELOG.md)
      ],
      docs: docs(),
      test_ignore_filters: [
        "test/plumbline/test_project.ex",
        "test/support/spec_climb/writer.exs",
        "test/plumbline/standard.exs",
        "test/plumbline/evals/custom_plugin/reference.ex",
        "test/plumbline/mutations/measurement.exs"
      ],
      dialyzer: [
        plt_local_path: System.get_env("PLUMBLINE_PLT_DIR"),
        plt_add_apps: [
          :mix,
          :ex_unit,
          :doctor,
          :decimal,
          :credo,
          :dialyxir,
          :req,
          :yamerl,
          :jido_harness
        ]
      ],
      deps: deps()
    ]
  end

  def application, do: [extra_applications: [:tools]]

  defp docs do
    [
      main: "overview",
      source_ref: "v#{@version}",
      extras:
        ~w(guides/overview.md guides/getting-started.md guides/sources.md guides/github.md guides/tune.md guides/contracts.md guides/ci-and-locks.md CHANGELOG.md),
      groups_for_extras: [Guides: ~r/^guides\//, Project: ["CHANGELOG.md"]],
      groups_for_modules: [
        "Public API": [
          Plumbline,
          Plumbline.Standard,
          Plumbline.Check,
          Plumbline.Assessment,
          Plumbline.APICase,
          Plumbline.BehaviorCase,
          Plumbline.Measurement,
          Plumbline.Project,
          Plumbline.Config
        ],
        "Plugin API": [Plumbline.Plugin, Plumbline.Command, Plumbline.Execution, Plumbline.Runner],
        "Built-in checks": ~r/^Plumbline\.(Plugins|Credo)\./,
        "Mix tasks": ~r/^Mix\.Tasks\.Plumbline/,
        Internals: ~r/^Plumbline\./
      ]
    ]
  end

  defp deps do
    [
      {:jido_harness,
       github: "agentjido/jido_harness",
       ref: "423107de0d804223c0c47ade217321df81fec779",
       only: [:dev, :test],
       runtime: false},
      {:lynx, "~> 0.4.0", only: :test},

      # HTTP requests and static GitHub workflow inspection
      {:req, "~> 0.7.5", runtime: false},
      {:yamerl, "~> 0.10.0", optional: true, runtime: false},

      # Built-in quality checks
      {:credo, "~> 1.7", runtime: false},
      {:dialyxir, "~> 1.4", runtime: false},
      {:doctor, "~> 0.23.0", runtime: false},
      {:reach, "~> 2.8.4", only: :dev, runtime: false},
      {:ex_dna, "~> 1.6.0", only: :dev, runtime: false},

      # Documentation and releases
      {:ex_doc, "~> 0.40.0", only: :dev, runtime: false},
      {:git_ops, "~> 2.13.0", only: :dev, runtime: false},

      # Credo extensions for development and tests
      {:credo_contrib, "~> 0.4.0", only: [:dev, :test], runtime: false},
      {:credo_naming, "~> 2.1.0", only: [:dev, :test], runtime: false},
      {:ex_slop, "~> 0.4.5", only: [:dev, :test], runtime: false},
      {:jump_credo_checks, "~> 0.7.1", only: [:dev, :test], runtime: false},
      {:lex_credo, "~> 0.5.0", only: [:dev, :test], runtime: false},
      {:oeditus_credo, "~> 0.12.1", only: [:dev, :test], runtime: false}
    ]
  end
end
