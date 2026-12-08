# Saketa Migrator

Checked: 2026-12-08

Saketa Migrator is a desktop migration tool focused on SharePoint, Teams,
Slack→Teams and file-share migrations (tenant-to-tenant and intra-tenant).
Depth is on collaboration content; Exchange/identity workloads are not part of
the documented scope.

## Licensing model

Not publicly documented (quote). Release/version model with subscription
support.
<https://saketa.com/migrator-release-notes>

## Deployment / prerequisites

Windows desktop app with scheduler, user/group mapping files, "Turbo Mode"
high-speed option, and background execution.
<https://saketa.com/microsoft-teams-migration-tool>

## What moves (vendor-documented)

| Workload | Coverage | Notes / limits |
|---|---|---|
| SharePoint sites | Yes | Sites, libraries, permissions, metadata; SharePoint subsite→Team conversion supported. |
| File shares | Yes | File system folders→Team sites. |
| Teams structure + settings | Yes | Teams + associated SPO site + M365 group members, owners, settings, permissions. |
| Standard + private channels | Yes | Public and private channels, channel settings, files, permissions. |
| Shared channels | Not documented | Not found in fetched pages. |
| Channel conversations | Partial | Messages + replies + mentions + metadata migrate; conversations can also be exported as HTML pages (release notes). |
| Tabs | Yes | "Teams settings, Tabs & Apps" migrate; more Microsoft/SharePoint tab types added over releases; default wiki tabs supported. |
| Planner | Yes | "Microsoft Planner migrations are now supported in Saketa Teams migrations" (v5.5.0 release notes); Planner tab migration improved in v5.5.1. |
| OneNote | Partial | Not explicitly listed; wiki tabs supported — OneNote unclear. |
| Apps | Partial | "Tabs & Apps" migrate per product page; per-app-type detail not documented. |
| Private chats (1:1/group) | Partial | Slack→Teams DM migration documented; M365→M365 private chat coverage not found in fetched pages. |
| Slack source | Yes | Slack→Teams incl. DMs and external-user group chats. |
| Exchange/mailboxes | Not documented | No mailbox migration found on saketa.com pages fetched. |
| Identity/Entra ID | Partial | User & Group Mappings exist for user resolution; no identity-object migration. |
| Incremental | Partial | Scheduler + copy options; delta-pass behavior not explicitly documented in fetched pages. |
| Reporting | Yes | "Insightful Analytics", migration reports, bulk-migration reports. |
| Planner Premium / Teams for Education / Viva Engage / Forms / Bookings | Not documented | Not found in Saketa docs. |

## Scaling

- **Architecture**: single-machine desktop app (per fetched docs); background
  mode + scheduler.
- **Parallelism**: "Turbo Mode" high-speed option; multi-machine scaling not
  documented.
- **Delta**: scheduler for off-hours runs; incremental semantics not
  documented.
- **Licensing at scale**: quote; no published per-user model found.
- Best documented fit: Teams/SPO/Slack-heavy scopes rather than full-tenant
  (no mailbox workload documented).

## Sources

- Teams migration page: <https://saketa.com/microsoft-teams-migration/>
- Teams tool page: <https://saketa.com/microsoft-teams-migration-tool>
- Release notes (Planner/wiki/HTML-conversation support): <https://saketa.com/migrator-release-notes>
- Teams blog (coverage list): <http://saketa.com/blog/microsoft-teams-migration-using-saketa/>
