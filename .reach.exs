[
  layers: [
    core:
      ~w(Plumbline Plumbline.Assessment Plumbline.Check Plumbline.Measurement Plumbline.Result Plumbline.Standard),
    project:
      ~w(Plumbline.Config Plumbline.Project Plumbline.Evidence Plumbline.Recommendation Plumbline.Standards.* Plumbline.Plugins.* Plumbline.API Plumbline.APICase Plumbline.BehaviorCase Plumbline.Performance Plumbline.Credo.*),
    execution: ~w(Plumbline.Command Plumbline.Execution Plumbline.Runner Plumbline.Plugin),
    cli: ~w(Mix.Tasks.Plumbline Mix.Tasks.Plumbline.*)
  ],
  deps: [
    forbidden: [
      {:core, :project},
      {:core, :execution},
      {:core, :cli},
      {:execution, :project},
      {:execution, :cli},
      {:project, :cli}
    ]
  ]
]
