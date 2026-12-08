# Quest On Demand Migration (ODM)

Checked: 2026-12-08

Quest ODM is a SaaS migration platform (quest-on-demand.com) covering accounts,
mailboxes, public folders, OneDrive, SharePoint, Teams/M365 Groups, 1:1 chats,
Power BI, plus hybrid-AD/directory-sync and coexistence add-ons. Strong on
large enterprise / coexistence scenarios.

## Licensing model

Per unique **source account**, tiered subscriptions (documented tiers T1
Standard, T3 Collaboration, T5 Hybrid Identity, T7 Full Coexistence — higher
tiers add workloads and hybrid/coexistence features). Add-ons sold separately:
Directory Sync (per published object), Domain/Email Rewrite, Domain Move,
Device migration. A license is reserved on account matching and consumed on
first migration; consumed licenses cannot be freed. No public price list —
quote via Quest Sales/partner. Free 30-day trial with per-workload quotas.
<https://support.quest.com/on-demand-migration/kb/4375981/current-odm-subscriptions>, <https://support.quest.com/on-demand-migration/kb/4258900/on-demand-migration-license-limits>, <https://support-public.cfm.quest.com/61334_OnDemandMigration_UserGuide.pdf>

## Deployment / prerequisites

Pure SaaS — no install; source/target connections via consented Entra
applications. GCC High supported for mailbox migration but **no migration mode
(import API)** there — posting-as-migration-account behavior applies. Trial
quotas: 5 accounts; 5 GB/mailbox; 256 files or 256 MB per OneDrive; 5 GB per
SPO site or Team; chats = 2 most recent conversations ≤30 days.
<https://support-public.cfm.quest.com/61334_OnDemandMigration_UserGuide.pdf>

## What moves (vendor-documented)

| Workload | Coverage | Notes / limits |
|---|---|---|
| User / shared / resource / M365 Group / DL mailboxes | Yes | All mailbox types documented. |
| In-place archive | Yes | Archive migration supported. |
| Recoverable Items / holds | Partial | Recoverable Items incl. Purges and DiscoveryHolds migrate — under litigation-hold scenarios per user guide. Folder permissions: partial — not on Recoverable Items/archive. |
| Public folders | Yes | Supported. |
| Incremental / delta | Partial | Remigration only picks up changed mail/calendar/task/sticky-note items (documented scope). |
| Mail coexistence | Yes (add-on) | Domain/Email Rewrite and coexistence sold as add-ons (T7 = broadest coexistence). |
| OneDrive | Yes | Per-account migration; trial quota documented. |
| SharePoint | Yes | Site migration; sites >5 GB not discovered under trial. |
| Teams structure, standard + private channels | Yes | Teams/M365 Groups migration documented. |
| Channel messages | Yes (two modes) | Import-API mode (KB 4383714) posts as the original author with the original timestamp and keeps reactions (up to 250 reactions per post) for channel posts and private/group chats; standard Graph mode posts as the Migration Service account with author/time as text and no reaction emojis. |
| Channel settings | Partial | Limited to name/description/moderation. |
| Tabs | Partial | Per-tab support table (KB 4383532): some tabs re-created (Excel, Files); many skipped — content migrates via the SPO/OneDrive workload; SharePoint/OneNote/Planner tabs cannot be created at all (Graph API limit, KB 4375730). |
| OneNote | Partial | Notebook content migrates via file migration; the OneNote tab is not re-created — re-add manually (KB 4381482). |
| Planner | Not documented | Planner **tab** cannot be re-created (KB 4375730); whether plan content migrates is not explicitly confirmed — vendor question. |
| 1:1 / group chats | Partial | Migrated 1:1 chats become group chats; chat archive also written to HTML file with optional tab link. |
| Power BI | Partial | Shared workspaces, reports, semantic models (max 1 GB, subject to data-connection type), workspace/report/model permissions; dashboards, apps, dataflows, pipelines, personal workspaces unsupported; gateways created manually (user guide "What we migrate", KB 4385146). |
| Hybrid AD / directory sync | Yes (T5+, add-on) | On-prem AD accounts + Directory Sync add-on — unique among listed tools. |
| Devices | Partial (add-on) | Device migration add-on for workstations. |
| Google Workspace source | Not documented | No Google source found in ODM docs fetched. |
| Reporting | Yes | License report, consumption export, per-task reporting in portal. |
| Planner Premium | No | "Premium Planner plans are not supported due to a limitation of Microsoft Graph API" (<https://support.quest.com/on-demand-migration/kb/4378497/is-odm-is-able-to-migrate-premium-planners>). |
| Forms | No | "Microsoft forms are currently not supported by On Demand Migration" (<https://support.quest.com/on-demand-migration/kb/4378229/odm-are-microsoft-forms-supported>). |
| Power Automate / Power Apps | Partial | Listed in the "AD & Microsoft 365" and "Plus" plans (discovery only in the "Microsoft 365" plan) on the product page; no detailed scope in the help docs (<https://www.quest.com/products/on-demand-migration>). |
| Viva Engage / Bookings / Teams for Education | Not documented | Not found in fetched Quest docs. |

## Scaling

- **Architecture**: SaaS — Quest runs the platform; project/wave management
  in the portal; built for large enterprise/coexistence projects.
- **Parallelism / throughput**: not publicly documented in fetched pages —
  vendor question (throttling handled by the service).
- **Delta**: remigration of changed items; coexistence add-ons support long
  phased projects (Directory Sync, Domain Rewrite).
- **Licensing at scale**: per unique source account — cost grows linearly;
  consumed licenses can't be freed, so scope errors cost money.
- **Support**: subscription tiers T1–T7; support level not publicly priced.

## Key limitations to confirm

- Import-API mode: confirm whether it also keeps 1:1 chats as 1:1 (standard mode converts them to group chats, KB 4348257).
- Private/shared channel support level not fully enumerated in fetched pages.
- Shared channels: not found in docs — ask vendor.
- Folder permissions not on archive/Recoverable Items.

## Sources

- Import API for channels and chats (KB 4383714): <https://support.quest.com/on-demand-migration/kb/4383714/teams-migration-mode-import-api-for-conversations-across-teams-channels-chats>
- Chats re-posted by service account in standard mode (KB 4348257): <https://support.quest.com/on-demand-migration/kb/4348257/odmt-can-odm-migrate-teams-chats-as-already-read-in-the-target>
- Power BI scope (KB 4385146): <https://support.quest.com/on-demand-migration/kb/4385146/know-before-you-move-power-bi-migration-with-on-demand-migration>
- User guide (PDF): <https://support-public.cfm.quest.com/61334_OnDemandMigration_UserGuide.pdf>
- License limits: <https://support.quest.com/on-demand-migration/kb/4258900/on-demand-migration-license-limits>
- Subscriptions: <https://support.quest.com/on-demand-migration/kb/4375981/current-odm-subscriptions>
- Product page: <https://www.quest.com/products/on-demand-migration/teams>
- Tabs support table (KB 4383532): <https://support.quest.com/on-demand-migration/kb/4383532/odmt-microsoft-teams-tabs-supported-for-migration>
- OneNote tab KB: <https://support.quest.com/on-demand-migration/kb/4381482/onenote-tabs-not-appearing-in-teams-channel-after-tenant-to-tenant-migration-using-quest-on-demand>
- Planner/OneNote/SharePoint tab API limit (KB 4375730): <https://support.quest.com/zh-cn/on-demand-migration/kb/4375730/team-tabs-for-sharepoint-onenote-and-planner-are-unable-to-be-created-and-configured>
- User guide (HTML): <https://support.quest.com/technical-documents/on-demand-migration/current/user-guide/15>
