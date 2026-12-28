defmodule App.Advisories.CVSS do
  @moduledoc """
  Severity of an OSV advisory. Order of preference: the database's own rating (GitHub or Ubuntu),
  the score computed from the CVSS 3 vector and, for CVSS 4 vectors, an estimate from the impacts.
  """

  @labels %{
    "critical" => "critical",
    "high" => "high",
    "moderate" => "medium",
    "medium" => "medium",
    "low" => "low",
    "negligible" => "info",
    "unimportant" => "info"
  }

  @doc "`critical`, `high`, `medium`, `low` or `info`. With no information at all: `medium`."
  def severity(vuln) do
    scores = vuln["severity"] || []

    label(get_in(vuln, ["database_specific", "severity"])) ||
      label(find(scores, "Ubuntu")) ||
      from_v3(find(scores, "CVSS_V3")) ||
      from_v4(find(scores, "CVSS_V4")) ||
      "medium"
  end

  defp find(scores, type), do: Enum.find_value(scores, &(&1["type"] == type && &1["score"]))

  defp label(value) when is_binary(value), do: @labels[String.downcase(value)]
  defp label(_), do: nil

  defp metrics(vector),
    do:
      for(
        part <- String.split(vector, "/"),
        [k, v] <- [String.split(part, ":")],
        into: %{},
        do: {k, v}
      )

  # Formula from the CVSS 3.1 specification (base score).
  defp from_v3(nil), do: nil

  defp from_v3(vector) do
    m = metrics(vector)
    cia = %{"H" => 0.56, "L" => 0.22, "N" => 0.0}
    changed? = m["S"] == "C"

    with c when is_float(c) <- cia[m["C"]],
         i when is_float(i) <- cia[m["I"]],
         a when is_float(a) <- cia[m["A"]],
         av when is_float(av) <- %{"N" => 0.85, "A" => 0.62, "L" => 0.55, "P" => 0.2}[m["AV"]],
         ac when is_float(ac) <- %{"L" => 0.77, "H" => 0.44}[m["AC"]],
         ui when is_float(ui) <- %{"N" => 0.85, "R" => 0.62}[m["UI"]],
         pr when is_float(pr) <- privileges(m["PR"], changed?) do
      iss = 1 - (1 - c) * (1 - i) * (1 - a)

      impact =
        if changed?,
          do: 7.52 * (iss - 0.029) - 3.25 * :math.pow(iss - 0.02, 15),
          else: 6.42 * iss

      total = impact + 8.22 * av * ac * pr * ui
      total = if changed?, do: 1.08 * total, else: total

      if impact <= 0, do: "info", else: rating(Float.ceil(min(total, 10.0), 1))
    else
      _ -> nil
    end
  end

  defp privileges("N", _), do: 0.85
  defp privileges("L", changed?), do: if(changed?, do: 0.68, else: 0.62)
  defp privileges("H", changed?), do: if(changed?, do: 0.5, else: 0.27)
  defp privileges(_, _), do: nil

  defp rating(score) when score >= 9.0, do: "critical"
  defp rating(score) when score >= 7.0, do: "high"
  defp rating(score) when score >= 4.0, do: "medium"
  defp rating(_), do: "low"

  # The CVSS 4 score depends on a large table; this is only a conservative approximation from the impacts.
  defp from_v4(nil), do: nil

  defp from_v4(vector) do
    m = metrics(vector)
    highs = Enum.count(~w(VC VI VA SC SI SA), &(m[&1] == "H"))
    easy? = m["AV"] == "N" and m["AC"] == "L" and m["AT"] == "N" and m["PR"] == "N"

    cond do
      highs >= 2 and easy? -> "critical"
      highs >= 1 and m["AV"] == "N" -> "high"
      highs >= 1 -> "medium"
      Enum.any?(~w(VC VI VA SC SI SA), &(m[&1] == "L")) -> "medium"
      true -> "low"
    end
  end
end
