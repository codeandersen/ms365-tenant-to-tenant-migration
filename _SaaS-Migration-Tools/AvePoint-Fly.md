# AvePoint Fly

Checked: 2026-12-08

AvePoint Fly is a SaaS migration platform covering Exchange Online/on-prem,
Microsoft 365 Groups, Teams (+ Teams Chat), OneDrive, SharePoint Online,
**Power Platform**, Entra ID, Active Directory, devices (AD & Entra), Exchange
public folders, and Google/Slack/Box/Dropbox/file-share sources. Companion
tool "Aviator" handles ongoing restructuring/ad-hoc moves. Supports commercial,
Education and GCC High tenants.

## Licensing model

Subscription licensed per **user seat / OneDrive site** purchased — the Fly
docs show "purchased user seats/OneDrive sites" checked against scope in the
migration panel. No public price list — quote.
<https://guide.cdn.sharepointguild.com/avepoint/fly-user-guide/perform-onedrive-migrations/run-migrations-to-migrate-objects.html>

## Deployment / prerequisites

SaaS, no installation required ("without the need for any installation or
complex configuration"). App-profile and service-account authentication modes;
some object types only partially supported under app-profile auth (see support
lists).
<https://learn.avepoint.com/fly-user-guide/about-fly.html>

## What moves (vendor-documented)

| Workload | Coverage | Notes / limits |
|---|---|---|
| User mailboxes | Yes | Over-quota mailboxes migrate; inactive mailboxes and sign-in-blocked users supported. |
| Shared / resource / M365 Group mailboxes | Yes | Group + shared mailboxes; resource mailboxes >50 GB supported. |
| Archive mailbox | Yes | Auto-expanding archive: if destination fills, enable auto-expanding + run incremental. |
| Recoverable Items | Partial | Only the Deletions folder migrates. |
| Litigation hold | Partial | Migrating *held* source mailboxes is supported (held unlicensed mailbox still migrates); hold itself is config — docs recommend disabling hold/single-item-recovery on destination during repair reruns. |
| Public folders | Yes | "Exchange Online Public Folder" listed workload. |
| Incremental | Yes | Full → incremental based on SharePoint change logs; run within 60-day change-log retention. Migrate-permissions-only jobs available. |
| Exchange on-prem / Gmail sources | Yes | Exchange on-prem mailboxes, Gmail, Google Drive/Chat, Slack, Box, Dropbox, file shares, IMAP/POP3/PST. |
| OneDrive | Yes | OneDrive→OneDrive (+→Google Drive). |
| SharePoint Online | Yes | SPO→SPO (+→Google Drive); site collections, sites, lists/libraries, configs. |
| Teams structure + channels | Yes | Teams→Teams. |
| Teams Chat (1:1/group) | Partial | Dedicated "Microsoft Teams Chat" workload using Teams migration APIs; without a placeholder target account, 1:1 chats become group chats; long migration times/throttling noted on AvePoint's blog. |
| Planner | Yes | Planners listed among Aviator/migration objects. |
| Power Platform | Partial | Power Apps and cloud flows (automated/instant/scheduled/templates); desktop and business-process flows unsupported; destination connections must be pre-created by the service account (Power Automate support list, migration process docs). |
| Channel message fidelity | Partial | Replies supported; reactions, pins and reply options unsupported; conversations with more than 10 attachments go to HTML (Teams commercial support list). |
| Chat fidelity | Partial | 1:1 and meeting chats become group chats (meetings max 200 members); external chats unsupported; chat file attachments only from the "Microsoft Teams Chat Files" folder (Teams Chat support list). |
| Entra ID / AD / devices | Yes | Entra ID, Active Directory, AD & Entra ID device migration listed. |
| Meeting-link rewrite | Partial | Option to replace Teams meeting links in migrated calendar items; "Web join" links cannot be replaced. |
| Auto-Complete lists | Partial | Not migrated for M365 Group or archive mailboxes. |
| Reporting | Yes | Project/mapping dashboards, migration reports, error codes + troubleshooting guide. |
| Viva Engage / Power BI / Intune | No | Tenant-to-tenant process table lists Viva Engage, Power BI, Stream, Azure Information Protection and Microsoft Intune as "can be migrated: No" (<https://guide.cdn.sharepointguild.com/avepoint/fly-migration-process/tenant-to-tenant-migration-process/index.html>). |
| Planner Premium | No | "Premium planners are not supported in the migration" (Teams support list). |
| Teams for Education | Partial | Dedicated Education-to-Education support list; class-specific objects not checked (<https://learn.avepoint.com/fly-support-lists/about-support-lists.html>). |
| Forms / Bookings | Not documented | Not found in Fly docs. |

## Key limitation articles

- Teams Chat support list: <https://guide.cdn.sharepointguild.com/avepoint/fly-support-lists/microsoft-teams-chat-migration.html>
- Teams commercial support list: <https://guide.cdn.sharepointguild.com/avepoint/fly-support-lists/microsoft-teams-migration/migration-to-microsoft-teams/microsoft-365-commercial-environment-to-microsoft-365-commercial-environment-migration.html>
- Power Automate support list: <https://guide.cdn.sharepointguild.com/avepoint/fly-support-lists/power-platform-migration/supported-and-unsupported-object-types-for-power-automate-flows.html><https://learn.avepoint.com/fly-user-guide/about-fly.html>
- Support lists (per-workload supported/unsupported tables): <https://learn.avepoint.com/fly-support-lists/about-support-lists.html>
- Exchange Online support list: <https://guide.cdn.sharepointguild.com/avepoint/fly-support-lists/exchange-migration/migration-from-exchange-online.html>
- Migration policy notes (Recoverable Items = Deletions only, etc.): <https://guide.cdn.sharepointguild.com/avepoint/fly-migration-process/exchange-online-to-exchange-online-migration-process/preparation/14-design-the-migration-policy.html>
- Teams chat T2T blog: <https://www.avepoint.com/blog/migrate/migrate-teams-chats-in-t2t-migrations>
- Product page: <https://www.avepoint.com/products/content-migration>

## Scaling

- **Architecture**: SaaS; Aviator companion covers ongoing/ad-hoc moves.
- **Parallelism / throughput**: not publicly documented; AvePoint's own blog
  notes Teams-chat migrations can be slow under Microsoft throttling — ask for
  throughput numbers.
- **Delta**: incremental based on SPO change logs (60-day retention window).
- **Licensing at scale**: per user seat/site — linear cost; seats visible in
  the migration panel before runs.
- GCC High supported (tenant list in About Fly).

## Open points to confirm

- Channel message fidelity (import API vs. post-as-account) — support-list tables detail per-object support; confirm conversations/reactions rows.
- Shared channel support.
- Whether migrated channel posts and chats keep the original author and timestamp as native metadata (support lists do not state it).
