# Microsoft native tools (reference baseline)

Checked: 2026-12-04

The built-in option (paid per-user Cross-Tenant User Data Migration license, see below): the **cross-tenant migration orchestrator** (mailbox +
OneDrive + Teams chats + Teams meetings per user), the **cross-tenant mailbox
migration** (`New-MigrationBatch`, for shared/room/equipment mailboxes), and the
**cross-tenant OneDrive / SharePoint migration** (per-user / per-site moves). This
file is the baseline the third-party tools are compared against. Everything here
is documented on Microsoft Learn.

## Licensing model

- **Cross-Tenant User Data Migration** — one license per migrated user/mailbox,
  one-time, purchased on source or target. Whether shared/resource mailboxes
  consume one is not explicit on Learn — budget one per mailbox and confirm.
- **Cross-Tenant Shared Data Migration** — one license per 100 GB of SharePoint
  moved (20% grace), requires an Enterprise Agreement.
- Sources: <https://learn.microsoft.com/en-us/microsoft-365/migration/migration-orchestrator-1-overview>, <https://learn.microsoft.com/en-us/microsoft-365/migration/cross-tenant-sharepoint-migration>

## Deployment / prerequisites

Built-in (no tool to install). Requires: CTIM identity mapping in both tenants,
org relationship + migration endpoint + scope group, Teams federation,
OneDrive/SharePoint trust configuration, Exchange Online and Teams licences on
both source and target users during the move. Max 100 users per orchestrator
batch.
<https://learn.microsoft.com/en-us/microsoft-365/migration/migration-orchestrator-1-overview>

## What moves

| Workload | Coverage | Notes / limits |
|---|---|---|
| User mailboxes | Yes | Orchestrator; user-visible content + Recoverable Items. No Outbox, no hidden Teams chat folder, no signatures, no publicDelegates. |
| Shared / room / equipment mailboxes | Yes | Via `New-MigrationBatch` (not orchestrator). Only store-level permissions survive. |
| In-place archive | Yes | ArchiveGuid must be stamped on the target object; archive larger than target quota fails the move. |
| Auto-expanding archive | Partial | Move **fails** if a new aux archive is created mid-move; >12 aux archives blocked. |
| Public folders | No | Not covered by any cross-tenant tool. |
| Mailbox rules | Not documented | Learn lists only "user-visible content in the mailbox (email, contacts, calendar, tasks, and notes)" as migrated — rules not listed; recreate to be safe. |
| Folder/mailbox permissions | Partial | Only store-level permissions; Full Access/Send As/Send on Behalf must be re-applied. |
| Calendar / recurring meetings | Partial | Meetings move via the Meeting workload; RSVPs reset, modified occurrences keep old URL, only Default calendar, no channel meetings. |
| Mailboxes on hold | No | Any hold **blocks** the move (not skipped). |
| Mail coexistence / forwarding | Partial | Org relationship + forwarding set-up is manual, not a tool feature. |
| Incremental / delta | Partial | The mailbox keeps syncing in the background until `CompleteAfterDate`, then cuts over once; no delta passes after cutover (orchestrator overview + FAQ). |
| OneDrive | Yes | Content + permissions per the SPO identity map. Holds block, >5 TB/1M items/400-char paths fail, Customer Key blocks, no delta, redirects keep old links working until source deprovisioning. |
| SharePoint sites | Yes | Site content; Teams-connected sites carry SPO content only — not the Teams structure. User-defined-permission sensitivity labels block; pre-created target sites fail; workflows/web parts/apps do not move. |
| Teams team/channel structure | No | Orchestrator does not move teams or channels — recreate. |
| Channel messages | No | Not migrated by any native tool (playbook exports read-only archives). |
| 1:1 / group / meeting chats | Partial | Orchestrator moves chats with a long documented gap list: no self-chat, no external-initiated chats, no reactions, no apps/polls, no messages >4 MB, members removed before migration see no history, etc. |
| Teams meetings | Partial | Moves with limits: no recordings/transcripts/recaps/attendance, no live events/webinars/large meetings (>250), RSVPs reset, meetings >60 days keep old URL. |
| Tabs / apps / bots / Planner / OneNote | No | Recreate or third-party. |
| Entra ID users/groups | No | Identity mapping file, not object migration — target objects are pre-created by the project. |
| AD-synced (hybrid) users | Partial | Supported but adds complexity; source objects must be un-synced or re-anchored (playbook assumption). |
| Devices (Entra/Intune) | No | Not covered — devices re-enrol. |
| Guests | Partial | Guests keep content access only if mapped in the identity map; re-invite otherwise. |
| Security / M365 / distribution groups | No | Recreated in target by the project (not a tool feature). |
| Directory sync / coexistence | No | Not provided. |
| Power Apps / Power Automate / Power BI | No | Export/import manually. |
| Google Workspace source | No | Microsoft 365 → Microsoft 365 only; no cross-cloud (GCC↔commercial). |
| Reporting | Partial | Batch status + migration user statistics in EXO/admin; no consolidated project reporting. |

## Scaling

- **Architecture**: Microsoft-run service — no workers to deploy; throughput is
  whatever the service does.
- **Throughput**: Microsoft publishes no GB/hour figure and no SLA — "The
  timing information in this article is guidance only. It isn't a service
  level agreement (SLA)"; duration depends on data volume, workloads, batch
  size and "overall service traffic" (FAQ). Measure it in a pilot.
- **Parallelism**: orchestrator batches are limited to 100 users; "Customers
  may submit more than one batch to run concurrently". For more than 50,000
  mailboxes or very large mailboxes, contact the Microsoft account team (FAQ).
- **OneDrive/SharePoint queue**: at most 4,000 OneDrive and SharePoint sites
  moving or queued at one time, shared across orchestrator and the standalone
  tools (FAQ, OneDrive overview). A OneDrive is read-only for "a few minutes"
  during its move.
- **Workload sequencing**: with mailboxes in scope, only the mailbox syncs
  until `CompleteAfterDate`; OneDrive, Teams chats and Teams meetings "only
  begin … after the mailbox has already completed" (FAQ). Start mailbox
  batches at least two weeks before `CompleteAfterDate`. Users therefore work
  in the target without their OneDrive/chats for however long those workloads
  take after cutover — measure that window in the pilot.
- **Delta**: mailboxes sync continuously until cutover; OneDrive and
  SharePoint are one-time moves with no incremental passes.
- **Stalled cutover**: a mailbox still not cut over ~24 hours after
  `CompleteAfterDate` usually has a Data Consistency Score issue that needs
  admin approval (`Set-MigrationUser -ApproveSkippedItems`) or, if "Poor",
  Microsoft Support (FAQ).
- **Licensing at scale**: per user + per 100 GB SPO — cost scales linearly;
  SPO licenses require an Enterprise Agreement.
- Operationally cheap for small, clean scope; for large/phased projects the
  missing delta and per-workload limits (holds, 5 TB, archive caps) do the
  filtering for you.

## Sources

- Orchestrator overview: <https://learn.microsoft.com/en-us/microsoft-365/migration/migration-orchestrator-1-overview>
- Orchestrator end-user experience / known issues: <https://learn.microsoft.com/en-us/microsoft-365/migration/migration-orchestrator-7-end-user-exp>
- Orchestrator FAQ: <https://learn.microsoft.com/en-us/microsoft-365/migration/migration-orchestrator-8-faq>
- Cross-tenant mailbox migration: <https://learn.microsoft.com/en-us/microsoft-365/migration/cross-tenant-mailbox-migration>
- Cross-tenant OneDrive migration: <https://learn.microsoft.com/en-us/microsoft-365/migration/cross-tenant-onedrive-migration>
- Cross-tenant SharePoint migration: <https://learn.microsoft.com/en-us/microsoft-365/migration/cross-tenant-sharepoint-migration>
