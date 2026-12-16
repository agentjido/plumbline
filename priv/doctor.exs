%Doctor.Config{
  reporter: Plumbline.Plugins.Doctor,
  min_module_doc_coverage: 100,
  min_module_spec_coverage: 100,
  min_overall_doc_coverage: 100,
  min_overall_moduledoc_coverage: 100,
  min_overall_spec_coverage: 100,
  exception_moduledoc_required: true,
  struct_type_spec_required: true,
  ignore_paths: [~r{^test/support/}]
}
