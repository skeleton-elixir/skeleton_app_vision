defmodule App.Remediation do
  @moduledoc """
  "How to fix" a finding: ready-made commands for a PERSON to run. app-vision never executes anything.

  The texts come from the inventory and from external sources, so only what is shaped like a package name
  or a version gets into a command. Anything else becomes guidance without a command.
  """
  use Gettext, backend: AppWeb.Gettext

  @name ~r/\A@?[A-Za-z0-9][A-Za-z0-9._+\/-]*\z/
  @version ~r/\A[0-9][A-Za-z0-9._+~:-]*\z/

  @doc "`%{commands: [text], note: text}` for a finding, from the application's components."
  def for_finding(finding, components) do
    component = Enum.find(components, &(&1.name == finding.package and same?(&1, finding)))

    if safe?(@name, finding.package) do
      suggest(
        ecosystem(finding, component),
        finding.package,
        safe(@version, finding.fixed_in),
        direct(component)
      )
    else
      %{commands: [], note: gettext("Unusual package name: check it manually before acting.")}
    end
  end

  defp same?(component, finding),
    do: is_nil(finding.ecosystem) or component.ecosystem == finding.ecosystem

  defp ecosystem(%{ecosystem: nil}, %{ecosystem: ecosystem}), do: ecosystem
  defp ecosystem(finding, _), do: finding.ecosystem

  # Direct dependency that brought the package in; `nil` when it is direct itself (or unknown).
  defp direct(%{via: [first | _]}), do: safe(@name, first)
  defp direct(_), do: nil

  defp safe?(regex, value), do: is_binary(value) and Regex.match?(regex, value)
  defp safe(regex, value), do: if(safe?(regex, value), do: value)

  defp suggest("hex", name, fixed, direct) do
    stuck =
      if fixed,
        do:
          gettext("If the version does not reach %{version} or later, the limit is in mix.exs",
            version: fixed
          ),
        else: gettext("If the version does not go up, the limit is in mix.exs")

    fix =
      if direct,
        do:
          gettext(
            ": also update `%{direct}` (mix deps.update %{direct}), which brings in %{name}.",
            direct: direct,
            name: name
          ),
        else: gettext(": adjust the requirement of %{name}.", name: name)

    %{commands: ["mix deps.update #{name}", "mix hex.audit", "mix test"], note: stuck <> fix}
  end

  defp suggest("npm", name, fixed, nil) do
    target = if fixed, do: "#{name}@#{fixed}", else: "#{name}@latest"

    %{
      commands: ["npm install #{target}", "pnpm add #{target}", "yarn add #{target}"],
      note:
        gettext(
          "Use only the line of the project's package manager. For a development dependency, add -D."
        )
    }
  end

  defp suggest("npm", name, fixed, direct) do
    stuck =
      if fixed,
        do:
          gettext("if it does not reach %{version} or later, update `%{direct}`.",
            version: fixed,
            direct: direct
          ),
        else: gettext("if it does not go up, update `%{direct}`.", direct: direct)

    %{
      commands: ["npm update #{name}", "pnpm update #{name}", "yarn up -R #{name}"],
      note:
        gettext(
          "%{name} comes from `%{direct}`. Use only the line of the project's package manager;",
          name: name,
          direct: direct
        ) <> " " <> stuck
    }
  end

  defp suggest("pypi", name, fixed, direct) do
    target = if fixed, do: "'#{name}>=#{fixed}'", else: name

    %{
      commands: [
        "pip install --upgrade #{target}",
        "uv lock --upgrade-package #{name}",
        "poetry update #{name}"
      ],
      note: language_note(name, direct)
    }
  end

  defp suggest("rubygems", name, _fixed, direct) do
    %{commands: ["bundle update #{name}"], note: language_note(name, direct)}
  end

  # The inventory has the source package; apt installs the binaries, hence the lookup first.
  defp suggest("deb", name, fixed, _) do
    %{
      commands: [
        "sudo apt-get update",
        ~s|sudo apt-get install --only-upgrade $(dpkg-query -W -f='${source:Package} ${binary:Package}\\n' \| awk '$1=="#{name}"{print $2}')|
      ],
      note:
        fix_line(fixed) <>
          " " <>
          gettext(
            "In a Docker image, do not change the container: add `RUN apt-get update && apt-get upgrade -y` to the Dockerfile (or use a newer base image) and rebuild with `docker build --pull --no-cache`."
          )
    }
  end

  defp suggest("apk", _name, fixed, _) do
    %{
      commands: ["apk update", "apk upgrade"],
      note:
        fix_line(fixed) <>
          " " <>
          gettext(
            "In a Docker image, add `RUN apk update && apk upgrade` to the Dockerfile and rebuild with `docker build --pull --no-cache`."
          )
    }
  end

  defp suggest("runtime", name, fixed, _) do
    update =
      if fixed,
        do: gettext("Upgrade %{package} to %{version} or later", package: name, version: fixed),
        else: gettext("Upgrade %{package}", package: name)

    %{
      commands: [],
      note:
        update <>
          " " <>
          gettext(
            "in the base image (Dockerfile), in .tool-versions and in CI; then rebuild and publish."
          )
    }
  end

  defp suggest(_, name, fixed, _) do
    update =
      if fixed,
        do: gettext("Upgrade %{package} to %{version} or later", package: name, version: fixed),
        else: gettext("Upgrade %{package}", package: name)

    %{commands: [], note: update <> " " <> gettext("with the manager that installed it.")}
  end

  defp language_note(_name, nil),
    do: gettext("Use only the line of the project's package manager.")

  defp language_note(name, direct),
    do:
      gettext(
        "%{name} comes from `%{direct}`. Use only the line of the project's package manager;",
        name: name,
        direct: direct
      ) <> " " <> gettext("if it does not go up, update `%{direct}`.", direct: direct)

  defp fix_line(nil), do: gettext("Fix available.")
  defp fix_line(fixed), do: gettext("Fixed in %{version} or later.", version: fixed)
end
