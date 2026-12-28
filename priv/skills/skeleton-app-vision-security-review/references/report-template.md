[English](report-template.md) | [Português (Brasil)](report-template.pt-BR.md)

# Report template

In the user's language, direct, for a development and security team. No frills.

```
# Security review: <scope> · <date>

## Summary
- Applications analysed: N (M with a recent inventory)
- Open findings: X (critical: a · high: b · medium: c · low: d)
- Resolved since the last report: Y
- Attention: <applications with an old last_seen_at or no inventory>

## What changed since the last report
- <package> in <application>: <old version> → <current version> (resolved)
(Use `resolved_since_last_report`. If nothing changed, say so.)

## Recommended actions (in priority order)
1. <application> · <severity> · <CVE>
   What: <package> <version> → <fixed_in>. <why it matters, in one sentence>
   How: `<command>` (update the direct dependency <name>, which brings in <transitive package>)
   Upgrade risk: <major jump? API change?>
   Reachability: <reachable | unreachable | not verified> · Source: <link>

## Open findings
| Application | Package | Version | Severity | CVE | Fixed in | Reachable |
|---|---|---|---|---|---|---|

## Dismissed
- <package> in <application>: <dismissal reason> (by <agent>)

## Limitations
- Sources consulted: <list>
- The inventory shows what was running when the application booted (last reading: <date>).
- Reachability not verified for: <list>
```

Rules: order the actions by severity and reachability; group a fix that applies to several applications; never
leave out the limitations.
