import Config

if config_env() == :dev do
  requirement = &~s({:plumbline, "~> #{&1}")

  config :git_ops,
    mix_project: Plumbline.MixProject,
    repository_url: "https://github.com/agentjido/plumbline",
    version_tag_prefix: "v",
    managed_files: [
      {"mix.exs", :mix},
      {"README.md", requirement, requirement},
      {"guides/getting-started.md", requirement, requirement}
    ],
    types: [docs: [header: "Documentation"], style: [hidden?: true]]
end
