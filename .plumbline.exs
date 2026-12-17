[
  package_rules: true,
  plugins: [
    {Plumbline.Plugins.TestSuite,
     minimum: %{
       "test/plumbline/executor_test.exs" => 4,
       "test/plumbline/plugin_resolution_test.exs" => 9,
       "test/plumbline/project_plugin_test.exs" => 3,
       "test/plumbline/plugins/test_suite_test.exs" => 5
     }}
  ]
]
