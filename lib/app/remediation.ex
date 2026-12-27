defmodule App.Remediation do
  @moduledoc """
  "Como resolver" de um achado: comandos prontos para uma PESSOA rodar. O app-vision nunca executa nada.

  Os textos vêm do inventário e de fontes externas, então só entra num comando o que tem formato de nome
  de pacote ou de versão. Qualquer outra coisa vira uma orientação sem comando.
  """

  @name ~r/\A@?[A-Za-z0-9][A-Za-z0-9._+\/-]*\z/
  @version ~r/\A[0-9][A-Za-z0-9._+~:-]*\z/

  @doc "`%{commands: [texto], note: texto}` para um achado, a partir dos componentes da aplicação."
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
      %{commands: [], note: "Nome de pacote fora do padrão: confira manualmente antes de agir."}
    end
  end

  defp same?(component, finding),
    do: is_nil(finding.ecosystem) or component.ecosystem == finding.ecosystem

  defp ecosystem(%{ecosystem: nil}, %{ecosystem: ecosystem}), do: ecosystem
  defp ecosystem(finding, _), do: finding.ecosystem

  # Dependência direta que trouxe o pacote; `nil` quando ele próprio é direto (ou não se sabe).
  defp direct(%{via: [first | _]}), do: safe(@name, first)
  defp direct(_), do: nil

  defp safe?(regex, value), do: is_binary(value) and Regex.match?(regex, value)
  defp safe(regex, value), do: if(safe?(regex, value), do: value)

  defp suggest("hex", name, fixed, direct) do
    %{
      commands: ["mix deps.update #{name}", "mix hex.audit", "mix test"],
      note:
        "Se a versão não subir#{at_least(fixed)}, o limite está no mix.exs" <>
          if(direct,
            do: ": atualize também `#{direct}` (mix deps.update #{direct}), que traz #{name}.",
            else: ": ajuste o requisito de #{name}."
          )
    }
  end

  defp suggest("npm", name, fixed, nil) do
    target = if fixed, do: "#{name}@#{fixed}", else: "#{name}@latest"

    %{
      commands: ["npm install #{target}", "pnpm add #{target}", "yarn add #{target}"],
      note:
        "Use só a linha do gerenciador do projeto. Em dependência de desenvolvimento, acrescente -D."
    }
  end

  defp suggest("npm", name, fixed, direct) do
    %{
      commands: ["npm update #{name}", "pnpm update #{name}", "yarn up -R #{name}"],
      note:
        "#{name} vem de `#{direct}`. Use só a linha do gerenciador do projeto; se não subir#{at_least(fixed)}, atualize `#{direct}`."
    }
  end

  # O inventário traz o pacote-fonte; o apt instala os binários, por isso a busca antes.
  defp suggest("deb", name, fixed, _) do
    %{
      commands: [
        "sudo apt-get update",
        ~s|sudo apt-get install --only-upgrade $(dpkg-query -W -f='${source:Package} ${binary:Package}\\n' \| awk '$1=="#{name}"{print $2}')|
      ],
      note:
        "Correção#{at_least(fixed)}. Em imagem Docker, não altere o container: coloque `RUN apt-get update && apt-get upgrade -y` no Dockerfile (ou use uma imagem base mais nova) e reconstrua com `docker build --pull --no-cache`."
    }
  end

  defp suggest("apk", _name, fixed, _) do
    %{
      commands: ["apk update", "apk upgrade"],
      note:
        "Correção#{at_least(fixed)}. Em imagem Docker, coloque `RUN apk update && apk upgrade` no Dockerfile e reconstrua com `docker build --pull --no-cache`."
    }
  end

  defp suggest("runtime", name, fixed, _) do
    %{
      commands: [],
      note:
        "Atualize #{name}#{if fixed, do: " para #{fixed} ou superior", else: ""} na imagem base (Dockerfile), no .tool-versions e no CI; depois reconstrua e publique."
    }
  end

  defp suggest(_, name, fixed, _),
    do: %{
      commands: [],
      note: "Atualize #{name}#{at_least(fixed)} pelo gerenciador que o instalou."
    }

  defp at_least(nil), do: ""
  defp at_least(fixed), do: " para #{fixed} ou superior"
end
