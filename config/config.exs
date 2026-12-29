import Config

if config_env() == :dev do
  requirement = fn version ->
    prefix = if String.contains?(version, "-"), do: "", else: "~> "
    ~s({:plumbline, "#{prefix}#{version}")
  end

  config :git_ops,
    version_source: :tags,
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
