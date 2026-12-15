rules =
  case System.get_env("PLUMBLINE_CREDO_RULES") do
    nil ->
      Plumbline.credo_rules()

    modules ->
      for name <- String.split(modules, "\n"), do: {Module.concat([name]), exit_status: 1}
  end

%{configs: [%{name: "default", checks: %{enabled: rules}}]}
