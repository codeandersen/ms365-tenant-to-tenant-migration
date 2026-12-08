# CloudM Migrate

Checked: 2026-12-08

CloudM Migrate covers Microsoft 365 ↔ Google Workspace ↔ other platform
migrations including full tenant-to-tenant (mail, drive, calendars, Teams,
Groups, SharePoint). Available as **Hosted (SaaS)** or **Self-Hosted**
(Windows servers you own — primary + optional secondary servers for parallel
processing; no CloudM component in the data path).

## Licensing model

Per **destination entity** license, bound to destination domain + source→dest
platform pair, ~1-year term, consumed on first migration run (unlimited delta
passes for that entity afterward, non-reclaimable). Classes: Mail Only (per
mailbox), Unlimited Single User (mail+drive+calendar+contacts per user),
Shared Data (SharePoint/Teams per 100 GB).
<https://support.cloudm.io/hc/en-us/articles/9235048809116-How-is-CloudM-Migrate-licensed-How-are-licenses-consumed>

## Deployment / prerequisites

- **Hosted**: dedicated instance per customer on CloudM's platform; up to
  **155 concurrent threads** max.
- **Self-Hosted**: primary + N secondary Windows servers; PostgreSQL+Redis;
  default 20 worker processes per secondary (configurable); parallel data-type
  processing splits each user across 2 workers (default enabled).
<https://support.cloudm.io/hc/en-us/articles/20774127364252-Choosing-Your-CloudM-Migrate-Deployment-Hosted-vs-Self-Hosted>, <https://support.cloudm.io/hc/en-us/articles/9116416488732-CloudM-Migrate-Self-Hosted-Architecture-Security>, <https://support.cloudm.io/hc/en-us/articles/18214921720988-Processing-data-types-in-parallel>

## What moves (vendor-documented)

| Workload | Coverage | Notes / limits |
|---|---|---|
| User mailboxes | Yes | Mail, folders, contacts, calendars, tasks via EWS (EWS retirement watchpoint documented — affects projects into late 2026+). |
| Shared mailboxes | Yes | Dedicated batch type recommended. |
| Resource calendars | Yes | Resource/room bookings re-bind via Address Replacement CSV. |
| Archive mailboxes | Not documented | Not in the pages fetched. |
| Incremental / delta | Yes | Documented multi-phase project model: bulk pass → delta pass(es) → finalize. |
| Identity mapping | Required | Address Replacement CSV re-assigns permissions/bookings/delegations; unmapped addresses leave content pointing at the old tenant. |
| OneDrive | Yes | Drive data per-user. |
| SharePoint | Yes | Team sites + ACLs "where supported". |
| M365 Groups | Yes | Group mail/drive/content. |
| Teams structure + channels | Yes | "Teams Direct Migration" mode (import-mode style): channels, conversations, drive. `Finalize Teams Direct Migration` opens the team for use — no further migrations after finalizing. |
| Private channels | Partial | Cannot migrate in Direct Migration mode — separate single final run (Drive+Conversations only); drive data consumes Shared-Data 100 GB licenses. |
| Channel tabs | Partial | "Migrate Teams Channel Tabs" setting — runs in the Teams finalization phase; covers web + Office/PDF document tabs. |
| Planner | Partial | "Migrate Teams Planner" (plans/buckets/tasks) runs in the finalization delta phase. |
| Channel conversations | Yes | Direct Migration migrates conversations into the new team; alternatively exportable as email and/or document. |
| Private chats (1:1/group) | Partial | "Rehydrate Teams Private Chats" restores only the most recent messages (up to 10) into Teams; older messages are archived into the user's mailbox (user-migration guide, destination settings). |
| Channel message fidelity | Partial | Direct Mode keeps the original created time, reply chain, inline images, @mentions and file links; reactions, emojis, stickers, rich text, videos, code snippets, quotes, announcements, private and shared channels are out of scope (Teams-to-Teams article). |
| Google Workspace source | Yes | Core platform pair. |
| Reporting | Yes | Per-batch/entity reporting; migration audit via console. |
| Planner Premium / Teams for Education / Viva Engage / Forms / Bookings | Not documented | Not found in CloudM docs (Google Forms → Microsoft 365 is documented, not Microsoft Forms tenant-to-tenant). |

## Scaling

- **Architecture**: SaaS hosted or self-hosted Windows server farm — only
  tool here with a documented horizontal scale-out model (primary +
  secondary servers).
- **Parallelism**: hosted max 155 threads; self-hosted secondary = 20 worker
  processes default (adjustable); each user = 1 worker (2 with parallel
  data-types, halving user concurrency but finishing faster).
- **Batches/waves**: dedicated batch per entity type recommended; Teams needs
  its own multi-pass batch.
- **Delta**: unlimited delta passes per consumed license.
- **Licensing at scale**: per-user + per-100 GB shared data — cost scales
  linearly; renames during delta don't reconsume.
- Source: architecture & licensing articles cited above.

## Sources

- Teams-to-Teams migration (Direct Mode scope): <https://support.cloudm.io/hc/en-us/articles/15656497371292-Migrating-Microsoft-Teams-to-Microsoft-Teams>
- User migration (private-chat rehydration): <https://support.cloudm.io/hc/en-us/articles/15591594857116-Migrating-Microsoft-365-Users-to-Microsoft-365-Users>
- Destination settings: <https://support.cloudm.io/hc/en-us/articles/14390963533212-Microsoft-365-Destination-Settings>
- T2T best-practice guide (multi-phase model): <https://support.cloudm.io/hc/en-us/articles/21038392794012-Best-Practice-Guide-Microsoft-365-Tenant-to-Tenant-Migrations>
- Supported platforms/entities/data types: <https://support.cloudm.io/hc/en-us/articles/20790945727644-Supported-Platforms-Entities-and-Data-Types>
- M365→M365 watchpoints: <https://support.cloudm.io/hc/en-us/articles/30324382901148-Microsoft-365-to-Microsoft-365-Migration-Watchpoints>
- Source settings (Teams options): <https://support.cloudm.io/hc/en-us/articles/14390797921564-Microsoft-365-Source-Settings>
- Product page: <https://www.cloudm.io/migrate/tenant-to-tenant-microsoft-365-migration>

## Open points to confirm

- Shared/private-channel coverage beyond the private-channel final pass; shared channels not mentioned in fetched docs.
- Archive mailbox support; holds/Recoverable Items handling.
- Mailbox rules, folder permissions.
