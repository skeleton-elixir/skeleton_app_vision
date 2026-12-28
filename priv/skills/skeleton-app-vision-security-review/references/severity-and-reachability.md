[English](severity-and-reachability.md) | [Português (Brasil)](severity-and-reachability.pt-BR.md)

# Severity and reachability

## Severity (`severity`)

Start from the advisory's severity (CVSS), then adjust with context:

| Value | When |
|---|---|
| `critical` | Remote code execution or total data leak, exploitable without authentication, in an exposed component. |
| `high` | Large impact (authentication bypass, arbitrary write, easy denial of service) or critical but needing a hard condition. |
| `medium` | Limited impact or requiring specific conditions (unusual configuration, prior access). |
| `low` | Small impact or hard to exploit. |
| `info` | Not a vulnerability, but worth recording (abandoned package, version out of support). |

Do not lower severity just because "we probably don't use it". That is reachability, and it is recorded separately.

## Reachability (`reachability`)

It answers: **does the application call the vulnerable function?**

- `reachable`: there is evidence that the code (or a dependency it uses) calls the affected part. Describe the
  path in `evidence` (e.g. `Plug.Parsers.MULTIPART.parse/5 ← Endpoint`).
- `unreachable`: there is evidence that the affected part is **not** used (e.g. the advisory affects only the
  development server and the application runs the production build).
- `unknown`: **the default.** Use it when there is no evidence, which is the most common case. Do not guess.

How to verify with the code (when you have it): find where the package is imported (`grep` for `import`,
`require`, `alias` or the package's module), follow it to the function named in the advisory and see whether any
path in the app calls it. Record the result and the path in `evidence` (e.g.
`lib/app_web/endpoint.ex:14 → Plug.Parsers`). If the advisory does not say which function is affected, do not
guess: use `unknown`.

How reachability changes priority:

- `reachable` + `critical`/`high`: top of the list, "fix now".
- `unreachable`: keep reporting it (the version is still vulnerable, and the code can change), but with lower
  priority and the evidence recorded. Only use `dismiss_finding` if it really is a false positive or an accepted risk.
- `unknown`: prioritise by severity; say that reachability was not verified.

## Sizing the impact

`find_package` lists the applications that have the package and their versions. A vulnerability present in
several applications deserves more attention than the same one in a single app, and the fix can be coordinated.

The server already copies the finding to the other applications that use the package (`origin: "propagated"`):
`exact` on the same version, `probable` below `fixed_in`. Treat `probable` as a hypothesis to confirm. A
propagated finding never carries `reachability`: that depends on each application's code.
