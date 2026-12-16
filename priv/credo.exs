# Set a nonzero exit status even for categories Credo does not recognize.
rules =
  for name <- String.split(System.fetch_env!("PLUMBLINE_CREDO_RULES"), "\n") do
    {Module.concat([name]), exit_status: 1}
  end

%{configs: [%{name: "default", checks: %{enabled: rules}}]}
