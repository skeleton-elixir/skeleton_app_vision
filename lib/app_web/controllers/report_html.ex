defmodule AppWeb.ReportHTML do
  @moduledoc "Markup of the printable findings report. Always light, whatever the panel theme."
  use AppWeb, :html

  defp severity("critical"), do: gettext("Critical")
  defp severity("high"), do: gettext("High")
  defp severity("medium"), do: gettext("Medium")
  defp severity("low"), do: gettext("Low")
  defp severity(_), do: gettext("Info")

  defp status("open"), do: gettext("Open")
  defp status("resolved"), do: gettext("Resolved")
  defp status("dismissed"), do: gettext("Dismissed")

  def findings(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html lang={AppWeb.Gettext.html_lang()}>
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <%!-- The title is the file name suggested when saving as PDF. --%>
        <title>app-vision-{Calendar.strftime(@generated_at, "%Y-%m-%d")}</title>
        <style>
          body { font: 13px/1.5 system-ui, sans-serif; color: #111; background: #fff; margin: 32px auto; max-width: 820px; padding: 0 16px; }
          h1 { font-size: 22px; margin: 0; }
          article { border-top: 1px solid #ccc; padding: 12px 0; break-inside: avoid; }
          h2 { font-size: 14px; margin: 0 0 4px; }
          pre { background: #f3f3f3; padding: 8px; white-space: pre-wrap; word-break: break-all; }
          .muted { color: #555; }
          button { font: inherit; padding: 8px 16px; cursor: pointer; }
          @media print { body { margin: 0; max-width: none; } button { display: none; } }
        </style>
      </head>
      <body>
        <button type="button" id="save-pdf" onclick="window.print()">{gettext("Save as PDF")}</button>
        <h1>{gettext("Security findings")}: {status(@status)}</h1>
        <p class="muted">
          {if @project,
            do: "#{@project.name} (#{@project.environment})",
            else: gettext("All applications")} · {length(@findings)} · {Calendar.strftime(
            @generated_at,
            gettext("%Y-%m-%d %H:%M UTC")
          )}
        </p>

        <p :if={@findings == []}>{gettext("No findings.")}</p>

        <article :for={f <- @findings}>
          <h2>[{severity(f.severity)}] {f.advisory_id || "-"} · {f.package} · {f.project_label}</h2>
          <p>{f.title}</p>
          <p class="muted">
            {gettext("Version")}: {f.current_version || f.installed_version}
            <span :if={f.fixed_in}> · {gettext("Fixed in")}: {f.fixed_in}</span>
          </p>
          <p :if={f.recommendation}>{f.recommendation}</p>
          <p :if={f.solution}>
            <strong>{gettext("Solution (written by AI, review before running)")}:</strong>
            {f.solution}
          </p>
          <pre :if={f.how_to_fix && f.how_to_fix.commands != []}>{Enum.join(f.how_to_fix.commands, "\n")}</pre>
          <p :if={f.how_to_fix} class="muted">{f.how_to_fix.note}</p>
          <p :if={f.resolution_note} class="muted">{f.resolution_note}</p>
        </article>
      </body>
    </html>
    """
  end
end
