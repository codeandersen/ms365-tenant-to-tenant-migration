# Cloudiway

Checked: 2026-12-08

Cloudiway is a SaaS migration/coexistence platform covering mail, files,
sites, Teams, M365 Groups, archives, 1:1 chats, Slack and Google Workspace.
Notable for coexistence features (GAL sync, free/busy, mail routing) alongside
migration.

## Licensing model

Per-user license per migration type, sold in published bundles (Standard
single-workload, Premium Mail+Drive, Super Premium +Archive, Tenant Migration
all-workloads, Collaborative for Teams/Slack/Chat, per-TB Document bundle).
Licenses **never expire**, unlimited delta passes included (delta passes
consumable for 90 days after license consumption per license doc). Published
bundle pricing on cloudiway.com; volume/large migrations by quote.
<https://cloudiway.com/pricing/>, <https://help.cloudiway.com/article/license-management/>

## Deployment / prerequisites

SaaS via source/target connectors + consented Entra app. Teams migration runs
app-only; **MFA must be removed on the target migration account** for 1:1 chat
migration and for delta passes into import-mode teams (both flagged as being
worked on). Users need Teams licenses both sides for chat migration.
<https://cloudiway.com/documentation/cross-tenant-microsoft-teams-migration-guide/>, <https://help.cloudiway.com/article/one-one-chat-messages-migration-teams/>

## What moves (vendor-documented)

| Workload | Coverage | Notes / limits |
|---|---|---|
| Mailboxes / archives | Yes | Mail and archive workloads; in-place/online archives migrate (mail guide). |
| Shared mailboxes | Yes | Dedicated shared-mailbox list with auto-detection; permissions handled automatically. |
| Room / equipment | Yes | Listed as migrated (mail guide + product page). |
| Mailbox rules | Yes | Inbound rules migrate. |
| Folder/mailbox permissions | Yes | "Permissions and Delegations" incl. Send As / Send on Behalf migrate. |
| Calendar | Yes | Primary + secondary calendars; recurring appointments. |
| Distribution lists | Yes | DLs, security groups, mail-enabled groups migrate with membership intact (product page). |
| Litigation hold | Partial | Product page lists Litigation Hold data migrated for Office 365 (mailboxes on hold pass content; the hold configuration itself is not migrated by any tool). |
| Public folders | Partial | **Conflicting vendor statements**: the mail-migration guide lists "Public folders (not supported)" while the Exchange product page/FAQ says "Public folder migration is supported" → verify with vendor. |
| Not migrated (documented) | No | Mail guide: signatures, out-of-office messages, calendar attachments, task steps, Skype conversation history, external sharing links. |
| Drive (OneDrive) | Yes | Mail+Drive bundles. |
| SharePoint sites | Yes | Sites workload (25 GB/license standard). |
| M365 Groups | Yes | Groups migrate alongside Teams. |
| Teams structure + private channels | Yes | Teams recreated with owners/members, settings, logos, standard + private channels, associated SPO sites, group mailboxes. Private channels handled **after** import mode closes (Import API can't create them in migration mode — Cloudiway migrates them post-close via standard APIs). |
| Archived teams | No | Must unarchive → migrate → re-archive. |
| Channel conversations | Partial | Uses Microsoft **Teams Import APIs** (original timestamps/authors preserved); limit **1,000 most recent posts/channel**; configurable direct-injection vs. HTML export for older messages. |
| Channel tabs | Partial | Conversations/Files/Planner/OneNote/Office tabs migrate; config may need adjustment. |
| Planner | Yes | Tasks: titles, buckets, assignees, due dates, labels, checklists, attachments. |
| OneNote / wiki | Yes | OneNote + default wiki content migrate. |
| 1:1 chats | Partial | Separate pass via User migration: **100 most recent** messages injected live per chat as native Teams messages with original timestamps, sender, attachments, inline images, emojis and reactions (1:1 chat guide); up to **1,000/chat** as HTML archive to the user's OneDrive; older = HTML reference files; requires MFA off on target migration account + licenses both sides. |
| External sharing / guests | No | Internal permissions retained; external sharing/guest access does not migrate — re-invite guests. |
| Mapping table | Required | Exhaustive address mapping required — any missing address means lost permissions/metadata (auto-populated on discovery). |
| Incremental / delta | Yes | Unlimited delta passes included with licenses. |
| Coexistence | Yes | GAL sync, free/busy, mail routing coexistence products. |
| Google Workspace / Slack | Yes | Documented sources. |
| Devices / Power Platform / Power BI | No / Not documented | No device migration ("Laptop" excluded from tenant bundle); Power Platform/Power BI not documented. |
| Reporting | Yes | Audit, per-item status, project dashboards. |
| Identity (users/groups) | Partial | User discovery + mapping table; DLs/security/mail-enabled groups migrate with membership; no hybrid-AD directory sync like Quest (GAL sync for coexistence instead). Cloudiway also sells an orchestrator wrapper around Microsoft's native cross-tenant mailbox engine (adds permission dump/restore around it). |
| Planner Premium / Teams for Education / Viva Engage / Forms / Bookings | Not documented | Not found in Cloudiway docs. |

## Key documentation

- Teams migration guide: <https://cloudiway.com/documentation/cross-tenant-microsoft-teams-migration-guide/>
- Teams guide (help center): <https://help.cloudiway.com/article/teams-migration-guide/>
- 1:1 chat guide: <https://help.cloudiway.com/article/one-one-chat-messages-migration-teams/>
- Import API details (private-channel handling): <https://help.cloudiway.com/article/microsoft-teams-import-apis/>
- FAQs: <https://help.cloudiway.com/article/microsoft-office-365-migration-faqs/>
- License management: <https://help.cloudiway.com/article/license-management/>
- Pricing: <https://cloudiway.com/pricing/>
- Mail migration guide (migrated/not-migrated lists): <https://cloudiway.com/documentation/microsoft-365-mail-migration/>
- Shared mailbox guide: <https://help.cloudiway.com/article/shared-mailbox-migration/>
- Mailbox product page (incl. litigation-hold/DL rows): <https://cloudiway.com/products/mailbox-migration-tool/>
- Native-engine orchestrator wrapper: <https://cloudiway.com/documentation/cross-tenant-mailbox-migration-orchestrator-user-guide/>

## Scaling

- **Architecture**: SaaS connector platform.
- **Parallelism / throughput**: mail guide documents Microsoft throttling;
  worker counts not publicly documented.
- **Delta**: unlimited delta passes per license (90-day consumable window
  per license doc).
- **Licensing at scale**: per-user licenses — linear; licenses never expire,
  reusable for delta within the window; non-transferable.
- **Coexistence at scale**: GAL sync/free-busy/mail routing suit long phased
  projects.
- Caveat: MFA removal on the target migration account required for 1:1 chats
  + delta into import-mode teams — operational friction at scale.

## Open points to confirm

- Public folders: vendor statements contradict (mail guide "not supported" vs. product page "supported").
- Recoverable Items folders (Purges/DiscoveryHolds) handling — only "litigation hold data" is claimed on the product page.
- Sensitivity/retention label handling — not documented.
