defmodule Plumbline.Plugins.Doctor do
  @moduledoc "Check documentation and typespec coverage with Doctor."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check do
    {doctor, policy} =
      if File.regular?(".doctor.exs") do
        {".doctor.exs", "project override (.doctor.exs)"}
      else
        {Application.app_dir(:plumbline, "priv/doctor.exs"),
         "100% module docs, function docs and specs, struct types (excludes test/support)"}
      end

    {["doctor", "--config-file", doctor, "--raise", "--failed"], policy}
  end
end
