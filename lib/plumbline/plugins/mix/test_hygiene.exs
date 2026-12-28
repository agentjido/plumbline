# Use the default config name to retain Credo's standard file exclusions and rules.
{%{configs: [config]}, _} = Code.eval_file("plumbline_credo.exs", __DIR__)

hygiene = [
  Plumbline.Credo.NoGlobalEnvInAsyncTests,
  Plumbline.Credo.NoProcessSleepInTests,
  Plumbline.Credo.PreferSupervisedProcesses
]

replaced = [
  LexCredo.Check.Warning.NoProcessSleepInTests,
  LexCredo.Check.Warning.UseStartSupervised
]

other = Enum.reject(config.checks.enabled, fn {rule, _} -> rule in replaced end)
local = Enum.map(hygiene, &{&1, [exit_status: 1]})
%{configs: [put_in(config.checks.enabled, local ++ other)]}
