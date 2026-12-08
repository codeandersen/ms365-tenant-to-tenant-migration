# BitTitan MigrationWiz

Checked: 2026-12-08

MigrationWiz is BitTitan's SaaS mailbox/document/collaboration migration tool.
For tenant-to-tenant, the **Tenant Migration Bundle (TMB)** license covers
mailboxes, OneDrive, SharePoint, Teams and M365 Groups per user/team.

## Licensing model

Tenant Migration Bundle = per user **1 UMB** (User Migration Bundle: unlimited
mailbox + OneDrive) + **1 FCL** (Collaboration license: up to 100 GB of Teams
or SharePoint per license; larger Teams consume more licenses). Other license
types exist per workload (mailbox, archive, documents, public folders,
collaboration per-Team). Published per-license pricing on bittitan.com.
<https://help.bittitan.com/hc/en-us/articles/360047179814-Microsoft-Teams-Migration-FAQs>, <https://help.bittitan.com/hc/en-us/articles/58434510909211-Teams-Channel-Selection-Frequently-Asked-Questions-and-Troubleshooting>

## Deployment / prerequisites

Pure SaaS (no install). Commercial tenants only for Teams Private Chat —
GCC General/Low not supported for that migration type. GoDaddy tenants not
supported for Teams migrations. Private-chat projects: max 20 concurrent users.
<https://help.bittitan.com/hc/en-us/articles/25603590557979-Teams-Private-Chat-Migration-Guide>

## What moves (vendor-documented)

| Workload | Coverage | Notes / limits |
|---|---|---|
| User / shared / resource mailboxes | Yes | Standard mailbox projects. |
| Archive mailbox | Yes | Dedicated Personal Archive project type. |
| Recoverable Items / litigation hold | Partial | Recoverable items (Deletions/Purges/Versions/DiscoveryHolds) migrate via a dedicated project (`MigrateAllRecoverableItems=1`); archived recoverable items supported (M365→M365 only); no Recoverable-Items subfolders; hold data in archive must be moved to primary/RI first; non-mail items in RI folders fail (EWS type bug); Audits folder never migrates; inactive mailboxes must be restored first; holds/policies themselves do NOT migrate. |
| Public folders | Yes | Public folders→public folders or shared mailboxes only (not user/Group mailboxes); user + mail-enabled-sec-group permissions migrate (2010 SP1+/M365), not Default/Anonymous. |
| Mailbox rules | Partial | Server-side rules: Exchange 2010+ only. |
| Incremental / delta | Yes | Multi-pass delta is core MigrationWiz behavior (mailboxes/documents). |
| OneDrive | Yes | UMB includes OneDrive. |
| SharePoint | Yes | Document migrations; FCL licenses cover SPO by GB. |
| Teams structure, public + private + org-wide teams | Yes | Org-wide teams arrive as public (admin re-sets). Team picture/description/settings/member permissions migrate; channel settings migrate for public channels (general/private channel settings don't — API limitation). |
| Shared channels | No | Explicitly skipped, conversations not migrated. |
| Channel conversations | Partial | Most recent **60 threads/team** live at destination (root + replies); older history as downloadable HTML in a Conversation History tab. `TeamsMaxConversationPostPerTeam` raises the limit (split across channels). Migrates formatting, quotes, emojis, code, links, GIFs, mentions-as-text, deleted-message markers. NOT: recordings, inline images/stickers, likes & reactions, file links and previews (migrated/not-migrated items). |
| Teams messaging policies | No | Global/custom messaging policies not supported. |
| 1:1 / group / meeting chats | Partial | Dedicated Private Chat migration: last **30 days** per chat rehydrated; no deleted messages, no tags/mentions; meeting chats migrate but lose the "meeting chat" tag (API limitation); default user mapping by display name only; both users need target Teams licenses; same-tenant src=dst unsupported. |
| Teams for Education | Partial | Classroom template only (+Classroom Notebook); PLC/Staff notebooks no; target provisioning required. |
| Planner / tabs / apps | Partial | Tabs/apps migrate per channel-settings list (create/update/remove tabs/connectors); Planner not explicitly listed — verify. |
| Google Workspace source | Yes | MigrationWiz supports Google sources (mailbox/docs). |
| Devices / Entra ID / Power Platform | No / Not documented | Device & identity-object migration not offered; UserActivation exists for account prep but no AD/Entra object sync. Power Platform not documented. |
| Reporting | Yes | Per-item migration status, error reports, retry; project-level stats. |
| Planner (basic) | Yes | Plans, buckets, tasks, checklists, attachments, comments as part of a Teams project (delegated permission in source); created-by/completed-by not migrated, bucket/task order kept on first pass only (<https://help.bittitan.com/hc/en-us/articles/1260805585810-Teams-to-Teams-Migrations-Migrating-Planner-Content>). |
| Teams for Education | Partial | Classroom-template teams incl. Class Notebook; PLC/Staff notebooks not supported; EDU/custom-template tenants should contact sales for a playbook (<https://www.bittitan.com/blog/from-the-experts/migrating-to-better-educational-collaboration/>). |
| Planner Premium / Viva Engage / Forms / Bookings | Not documented | Not found in BitTitan help. |

## Key limitation articles

- Migrated / not migrated items (master list): <https://help.bittitan.com/hc/en-us/articles/360041736314-MigrationWiz-Migrated-and-Not-Migrated-Items>
- Teams FAQs: <https://help.bittitan.com/hc/en-us/articles/360047179814-Microsoft-Teams-Migration-FAQs>
- Private chat guide: <https://help.bittitan.com/hc/en-us/articles/25603590557979-Teams-Private-Chat-Migration-Guide>
- Recoverable items guide: <https://help.bittitan.com/hc/en-us/articles/1260800180749-Recoverable-Items-Microsoft-365-or-Exchange-Migration-Guide>
- Exchange FAQ (litigation hold): <https://help.bittitan.com/hc/en-us/articles/360044783474-Exchange-Mailbox-Migrations-FAQ>

## Scaling

- **Architecture**: SaaS; per-item line-based migration with per-item status.
- **Parallelism**: private-chat projects capped at **20 concurrent users**
  (default, tuned to Microsoft throttling); `TeamsMaxConversationPostPerTeam`
  raises live post counts "may slow your migration".
- **Delta**: multi-pass delta is core behavior; staged cutovers natural.
- **Licensing at scale**: per-user (UMB) + per-100 GB (FCL/Teams) — linear;
  consumed licenses are permanent per entity.
- Support tiers not publicly documented in fetched pages.

## Open points to confirm

- Planner coverage inside Teams migrations.
- Auto-expanding archive handling (archive projects exist; aux-archive specifics not documented in fetched pages).
- Throughput/throttling guidance for large tenants.
