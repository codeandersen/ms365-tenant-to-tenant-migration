# Capability matrix — M365 tenant-to-tenant migration tools

Checked: 2026-12-08

Legend: **Yes** | **Partial** (see footnote) | **No** (vendor documents it as
unsupported) | **Not documented** (not found in vendor docs — never a guess).
Footnote keys per section; sources per cell live in the vendor files.

Nine tools are compared. To keep tables readable each group is split:

- **Table A**: Native, ShareGate, Quest ODM, AvePoint Fly, BitTitan MigrationWiz
- **Table B**: Cloudiway, CloudM Migrate, Saketa Migrator, Apps4.Pro Migration Manager

## Identity

Table A:

| Item | Native | ShareGate | Quest ODM | AvePoint Fly | BitTitan |
|---|---|---|---|---|---|
| Cloud users | Partial [i1] | Yes | Yes | Yes | Partial [i3] |
| AD-synced (hybrid) users | Partial [i2] | No [i5] | Yes [i6] | Yes | No |
| Guests | Partial [i1] | Yes [i13] | Not documented | Not documented | Not documented |
| Security groups | Partial [i1] | Yes | Yes | Yes | No |
| M365 groups | No [i8] | Yes | Yes | Yes | Yes |
| Distribution lists | Partial [i1] | Yes [i13] | Yes | Not documented | Not documented |
| Devices (Entra/Intune) | No | No [i9] | Partial [i10] | Yes | No |
| Directory sync / coexistence | No | No | Yes [i11] | Not documented | No |

Table B:

| Item | Cloudiway | CloudM | Saketa | Apps4.Pro |
|---|---|---|---|---|
| Cloud users | Partial [i4] | Yes [i15] | Partial [i16] | Partial [i16] |
| AD-synced (hybrid) users | Not documented | Not documented | Not documented | Not documented |
| Guests | No [i7] | Not documented | Not documented | Partial [i17] |
| Security groups | Yes [i14] | Partial [i18] | Partial [i16] | Partial [i16] |
| M365 groups | Yes | Yes | Yes | Yes |
| Distribution lists | Yes [i14] | Not documented | Not documented | Not documented |
| Devices (Entra/Intune) | No [i9] | No | No | No |
| Directory sync / coexistence | Yes [i12] | No | No | No |

[i1] Target objects pre-created by the project; the tool moves data, not identity. Guests/DLs/security groups recreated manually or via the CTIM identity map.
[i2] Hybrid supported but source objects must be handled per playbook (un-sync/re-anchor).
[i3] UserActivation exists for account prep/licensing; no AD/Entra object migration.
[i4] User discovery + mapping table; no AD-sync of objects.
[i5] T2T page states users "must be cloud accounts, not synced from an on-premises Active Directory" (scope ambiguous — ask vendor).
[i6] T5+ tiers + Directory Sync add-on; only tool here with on-prem AD account migration.
[i7] External sharing/guest access does not migrate; re-invite.
[i8] Teams-connected sites move SPO content only, not the group/team.
[i9] ShareGate: on roadmap (Ultimate "coming soon"). Cloudiway: "Laptop" excluded from tenant bundle.
[i10] Device migration add-on.
[i11] Directory Sync + Domain Rewrite add-ons.
[i12] GAL sync/free-busy/mail routing coexistence (not object sync).
[i13] Vendor blog: "ShareGate copies Entra ID users, guest users, security groups, Microsoft 365 groups, distribution lists, and group memberships" (sharegate.com/blog/microsoft-365-tenant-to-tenant-migration-tools).
[i14] Vendor product page: "Distribution lists, security groups, and mail-enabled groups are also migrated with membership intact" (cloudiway.com/products/mailbox-migration-tool).
[i15] "CloudM Migrate supports the creation of all supported entities" at destination (watchpoints doc).
[i16] User/group mapping tables for address conversion; no identity-object sync.
[i17] Guests migrate only if mapped to an equivalent target guest.
[i18] Group entities supported for creation/migration; detail per type not enumerated.

## Exchange

Table A:

| Item | Native | ShareGate | Quest ODM | AvePoint Fly | BitTitan |
|---|---|---|---|---|---|
| User mailboxes | Yes | Yes | Yes | Yes | Yes |
| Shared mailboxes | Yes | Yes | Yes | Yes | Yes |
| Room/equipment | Yes | Yes | Yes | Yes | Yes |
| In-place archive | Yes | Yes [e20] | Yes | Yes | Yes |
| Auto-expanding archive | Partial [e1] | Not documented | Not documented | Yes [e2] | Not documented |
| Public folders | No | No | Yes | Yes | Yes [e3] |
| Mailbox rules | Not documented [e22] | Yes [e20] | Not documented | Not documented | Partial [e4] |
| Folder/mailbox permissions | Partial [e5] | No [e6] | Partial [e7] | Not documented | Not documented |
| Calendar incl. recurring/Teams links | Partial [e8] | Yes [e24] | Yes | Partial [e9] | Yes |
| Mailboxes on hold | No [e10] | Partial [e25] | Partial [e11] | Yes [e12] | Partial [e13] |
| Mail coexistence / forwarding | Partial [e14] | Partial [e15] | Yes [e16] | Not documented | Not documented |
| Incremental / delta | Partial [e18] | Yes | Partial [e19] | Yes | Yes |

Table B:

| Item | Cloudiway | CloudM | Saketa | Apps4.Pro |
|---|---|---|---|---|
| User mailboxes | Yes | Yes | Not documented | Yes |
| Shared mailboxes | Yes | Yes | Not documented | Yes |
| Room/equipment | Yes | Partial [e27] | Not documented | Not documented |
| In-place archive | Yes | Not documented | Not documented | Yes |
| Auto-expanding archive | Not documented | Not documented | Not documented | Not documented |
| Public folders | Partial [e21] | Not documented | Not documented | Not documented |
| Mailbox rules | Yes | Not documented | Not documented | Not documented |
| Folder/mailbox permissions | Yes [e23] | Partial [e28] | Not documented | Not documented |
| Calendar incl. recurring/Teams links | Yes | Yes | Not documented | Yes |
| Mailboxes on hold | Partial [e26] | Not documented | Not documented | Not documented |
| Mail coexistence / forwarding | Yes [e17] | Not documented | Not documented | Not documented |
| Incremental / delta | Yes | Yes | Not documented | Partial [e29] |

[e1] Fails if a new aux archive is created mid-move; >12 aux archives blocked.
[e2] Enable auto-expanding at destination + rerun incremental if destination archive fills.
[e3] PF→PF or shared mailboxes only; not Default/Anonymous permissions.
[e4] Server-side rules, Exchange 2010+ sources only.
[e5] Store-level permissions only; Full Access/Send As/Send on Behalf manual.
[e6] Folder-level permissions not migrated.
[e7] Not on Recoverable Items/archive folders.
[e8] RSVPs reset; >60-day meetings keep old URL; Default calendar only.
[e9] Meeting-link rewrite optional; Web-join links not replaceable.
[e10] Any hold blocks the move entirely.
[e11] Recoverable Items incl. Purges/DiscoveryHolds migrate under litigation-hold scenarios.
[e12] Held/inactive/unlicensed source mailboxes migrate; hold config itself is not migrated by any tool.
[e13] RI content migrates via dedicated project with restrictions (see vendor file); hold config does not migrate.
[e14] Manual org-relationship/forwarding setup.
[e15] One-way forwarding source→target only.
[e16] Domain/Email Rewrite add-on.
[e17] Dedicated coexistence products (mail routing, GAL sync, free/busy).
[e18] Mailbox syncs continuously until `CompleteAfterDate`, then cuts over once; no delta passes after cutover.
[e19] Remigration picks up changed mail/calendar/task/sticky-note items only.
[e20] Vendor blog: "In-place archive mailboxes—migrate archive content alongside primary mailboxes, or complete it later using incremental migrations"; "Server-side rules—maintain user rules" (sharegate.com/blog/microsoft-365-tenant-to-tenant-mailbox-migration-with-sharegate).
[e21] Conflicting vendor statements: mail guide lists "Public folders (not supported)", Exchange product page/FAQ says PF migration supported → verify with vendor.
[e22] Learn lists only "user-visible content in the mailbox (email, contacts, calendar, tasks, and notes)" as migrated — rules not listed (learn.microsoft.com/microsoft-365/migration/cross-tenant-mailbox-migration).
[e23] "Permissions and Delegations" incl. Send As/Send on Behalf migrated (cloudiway.com/documentation/microsoft-365-mail-migration).
[e24] Recurring meetings recreated as series; optional new Teams meeting links (ShareGate vendor blog).
[e25] "Litigation Hold settings come along too" (vendor blog) — held content/Recoverable Items migration not stated.
[e26] Product page lists "Litigation Hold" data migrated for Office 365; hold configuration itself not migrated by any tool.
[e27] Resource/room bookings re-bind via the Address Replacement CSV (watchpoints doc).
[e28] Delegated access re-assigned via Address Replacement CSV; mailbox-folder permissions not itemized.
[e29] "Batch migration and delta passes" documented for Teams; general mailbox delta not explicitly stated in fetched pages.

## OneDrive

Table A:

| Item | Native | ShareGate | Quest ODM | AvePoint Fly | BitTitan |
|---|---|---|---|---|---|
| Content | Yes | Yes | Yes | Yes | Yes |
| Versions | Partial [o1] | Yes | Not documented | Not documented | Yes |
| Sharing permissions | Yes [o2] | Yes | Yes | Yes | Yes |
| Accounts on hold | No [o3] | Not documented | Not documented | Not documented | Not documented |
| Incremental | No [o4] | Yes | Not documented | Yes [o5] | Yes |

Table B:

| Item | Cloudiway | CloudM | Saketa | Apps4.Pro |
|---|---|---|---|---|
| Content | Yes | Yes | Not documented | Yes |
| Versions | Not documented | Not documented | Not documented | Not documented |
| Sharing permissions | Yes | Partial [o6] | Not documented | Yes |
| Accounts on hold | Not documented | Not documented | Not documented | Not documented |
| Incremental | Yes | Yes | Not documented | Yes |

[o1] Version handling not explicitly listed; moves current content + permissions.
[o2] Via SPO identity map.
[o3] Holds block the migration.
[o4] One-time move.
[o5] Change-log based; run within 60-day change-log retention.
[o6] Permissions re-assigned via Address Replacement CSV.

## SharePoint

Table A:

| Item | Native | ShareGate | Quest ODM | AvePoint Fly | BitTitan |
|---|---|---|---|---|---|
| Sites | Yes | Yes | Yes | Yes | Yes |
| Permissions (unique) | Yes [s1] | Yes | Yes | Yes | Yes |
| Versions | Not documented | Yes | Not documented | Not documented | Yes |
| Metadata / content types | Partial [s2] | Yes | Not documented | Not documented | Yes |
| Sensitivity labels | Partial [s3] | Yes [s4] | Not documented | Not documented | Not documented |
| Retention labels | Not documented | Not documented | Not documented | Not documented | Not documented |
| Lists / libraries | Yes | Yes | Yes | Yes | Yes |
| Pages / web parts | No [s5] | Yes | Not documented | Not documented | Yes |
| Workflows | No | Not documented | Not documented | Not documented | Not documented |
| Incremental | No [s6] | Yes | Not documented | Yes | Yes |

Table B:

| Item | Cloudiway | CloudM | Saketa | Apps4.Pro |
|---|---|---|---|---|
| Sites | Yes | Yes | Yes | Yes |
| Permissions (unique) | Yes | Partial [s7] | Yes | Yes |
| Versions | Not documented | Not documented | Not documented | Not documented |
| Metadata / content types | Not documented | Not documented | Yes [s8] | Partial [s9] |
| Sensitivity labels | Not documented | Not documented | Not documented | Not documented |
| Retention labels | Not documented | Not documented | Not documented | Not documented |
| Lists / libraries | Yes | Yes | Yes | Yes |
| Pages / web parts | Not documented | Not documented | Yes [s10] | Not documented |
| Workflows | Not documented | Not documented | Not documented | Not documented |
| Incremental | Yes | Yes | Partial [s11] | Partial [e29] |

[s1] Via identity map; user-defined-permission label sites block.
[s2] Content moves; term-store/content-type-hub settings not part of the move.
[s3] User-defined-permission sensitivity labels block the site move.
[s4] "Microsoft Purview sensitivity label migration" = Pro feature.
[s5] Pages move as content but web parts/apps don't rehydrate.
[s6] One-time move per site.
[s7] "ACLs where supported" (product page).
[s8] "Metadata as it is" (product page).
[s9] Site-level and global term groups migratable with Term Store admin (roles doc).
[s10] "Pages migration support in all Saketa Turbo migrations" (release notes).
[s11] Scheduler + copy options; delta semantics not explicitly documented.

## Teams

Table A:

| Item | Native | ShareGate | Quest ODM | AvePoint Fly | BitTitan |
|---|---|---|---|---|---|
| Team structure/settings | No | Yes | Yes | Yes | Yes |
| Standard channels | No | Yes | Yes | Yes | Yes |
| Private channels | No | Yes | Yes | Not documented | Yes |
| Shared channels | No | No | Not documented | Not documented | No |
| Channel messages live vs archive | No | Partial [t2] | Yes [t3] | Not documented | Partial [t4] |
| Reactions | n/a | Partial [t7] | Yes [t3] | No [t40] | No [t41] |
| 1:1 chats | Partial [t6] | Partial [t7] | Partial [t8] | Partial [t9] | Partial [t10] |
| Group chats | Partial [t6] | Partial [t7] | Partial [t8] | Partial [t9] | Partial [t10] |
| Meeting chats | Partial [t6] | Partial [t7] | Not documented | Partial [t9] | Partial [t12] |
| Tabs | No | Partial [t13] | Partial [t21] | Not documented | Partial [t14] |
| Apps | No | Partial [t16] | Not documented | Not documented | Partial [t14] |
| Planner | No | Partial [t17] | Partial [t22] | Yes | Not documented |
| OneNote | No | Yes [t23] | Partial [t24] | Not documented | Partial [t18] |
| Teams meetings | Partial [t19] | Not documented | Not documented | Not documented | No [t20] |
| Planner Premium | No | Not documented | No [t42] | No [t43] | Not documented |
| Teams for Education | No | Not documented | Not documented | Partial [t44] | Partial [t45] |

Table B:

| Item | Cloudiway | CloudM | Saketa | Apps4.Pro |
|---|---|---|---|---|
| Team structure/settings | Yes | Yes | Yes | Yes |
| Standard channels | Yes | Yes | Yes | Yes |
| Private channels | Yes [t1] | Partial [t25] | Yes | Yes |
| Shared channels | Not documented | Not documented | Not documented | Yes [t26] |
| Channel messages live vs archive | Partial [t5] | Yes [t27] | Partial [t28] | Yes [t38] |
| Reactions | Yes [t11] | No [t27] | Partial [t29] | No [t38] |
| 1:1 chats | Partial [t11] | Partial [t30] | Not documented | Partial [t31] |
| Group chats | Not documented | Partial [t30] | Not documented | Partial [t31] |
| Meeting chats | Not documented | Not documented | Not documented | Partial [t31] |
| Tabs | Partial [t15] | Partial [t32] | Yes | Yes |
| Apps | Not documented | Not documented | Partial [t33] | Partial [t34] |
| Planner | Yes | Partial [t35] | Yes | Yes [t36] |
| OneNote | Yes | Not documented | Partial [t37] | Yes |
| Teams meetings | Not documented | Not documented | Not documented | Yes [t31] |
| Planner Premium | Not documented | Not documented | Not documented | Yes [t36] [x1] |
| Teams for Education | Not documented | Not documented | Not documented | Yes [t46] |

[t1] Migrated post-close of import mode (API limit workaround).
[t2] 50 most recent posts live in Posts tab; older → Message history tab (authors/timestamps kept); PowerShell raises live count to 500 (product page).
[t3] Import-API mode (KB 4383714) posts as the original author with the original timestamp and keeps reactions (up to 250 reactions per post); standard Graph mode posts as the Migration Service account with author/time as text and no reactions (user guide "What we migrate").
[t4] 60 newest threads/team live; older = HTML in Conversation History tab; raisable via advanced option.
[t5] Import API = native posts w/ original timestamps/authors; ≤1,000 posts/channel; older → HTML.
[t6] Orchestrator moves chats with a long gap list (see Microsoft-Native.md).
[t7] "One-on-one, group, and meeting chats are copied with their full history under the original senders" — but all chats are created as group chats; every member must be mapped or chat skipped; no file attachments/bot/app/deleted messages; read status not kept; custom reactions unsupported; single-machine runs only; Pro/Ultimate (help article 17349730).
[t8] Standard mode: 1:1 chats become group chats and authorship/timestamps are text only (KB 4348257); Import-API mode covers private and group chats with original authors/timestamps (KB 4383714); optional HTML archive.
[t9] Support list: one-on-one and meeting chats are migrated as group chats (meeting chats max 200 members); external chats unsupported; the chat-message row says messages are "merged and posted by the delegated app profile's consent user".
[t10] Last 30 days only; no deleted messages/tags/mentions.
[t11] 1:1 chats: 100 most recent messages injected as native Teams messages with original timestamps, sender, attachments, inline images, emojis and reactions; up to 1,000 more per chat as an HTML archive in OneDrive (1:1 chat guide).
[t12] Migrate but lose the meeting-chat tag (API limit).
[t13] Microsoft tabs (Yammer, Power BI, Stream, Forms, Whiteboard) same-tenant only; Wiki/Flow unsupported; third-party tabs copy but need reconnecting (ShareGate Teams page FAQ).
[t14] Tabs/connectors add/remove listed as migrated settings; app installs themselves not.
[t15] Conversations/Files/Planner/OneNote/Office tabs; config may need adjustment.
[t16] Teams App Store apps migrate; custom apps not supported (product page).
[t17] Planner supported with documented limitations article.
[t18] Classroom Notebook (Education) only documented.
[t19] Moves with limits: no recordings/transcripts/recaps, no live events/webinars/>250-attendee meetings.
[t20] Recordings listed as not migrated; meetings as objects not listed.
[t21] Per-tab support table exists (KB 4383532): some tabs recreated (Excel, Files); many skipped — content migrates via SPO/OneDrive workload; SharePoint/OneNote/Planner tabs cannot be created (Graph API limit, KB 4375730).
[t22] Planner **tab** cannot be recreated (KB 4375730); whether plan content migrates not explicitly confirmed — vendor question.
[t23] Listed under "Everything we migrate" (sharegate.com/solutions/microsoft-teams-migration).
[t24] Notebook content migrates via file migration; OneNote tab not recreated — re-add manually (KB 4381482).
[t25] Private channels need a separate single final run (Drive+Conversations only); not part of Direct Migration.
[t26] Shared channels + linked sites migrate "completely"; shared-channel "People membership" supported (product page + guide).
[t27] Direct Mode (Teams import mode) rehydrates channel posts with the original created time, reply chain, inline images, @mentions and file links; out of scope: reactions, rich-text messages, videos, announcements, code snippets, stickers, emojis, quotes, cross-posts, private and shared channels (Migrating Microsoft Teams to Microsoft Teams article).
[t28] Messages+replies+mentions+metadata migrate; conversations also exportable as HTML pages (release notes).
[t29] Reactions/attachments listed in the vendor's conversation-migration description (blog).
[t30] Only the latest 10 messages are rehydrated into Teams; older messages are archived to the user's mailbox ("Rehydrate Teams Private Chats" setting, user-migration and destination-settings docs).
[t31] Full history (optional start date), but "Source Username, Message Original Posted Date Time (Supported as a HTML)" — sender and time are kept as text, not native metadata; attachments and inline images as links; self-chats and externally initiated chats excluded; reactions not listed (private chat guide).
[t32] "Migrate Teams Channel Tabs" option in finalization phase (web + Office/PDF document tabs).
[t33] "Tabs & Apps" migrate per product page; per-app-type detail not documented.
[t34] OneNote/Wiki/Planner/Office/PDF/website tabs listed; custom apps unclear.
[t35] "Migrate Teams Planner" option runs in the finalization delta phase.
[t36] Incl. Planner Premium (sprints, dependencies, goals, sub-tasks).
[t37] Default wiki tabs supported (release notes); OneNote explicitly unclear.
[t38] Channel messages are posted with the delegated `ChannelMessage.Send` permission plus a configurable conversation prefix (no Teamwork.Migrate.All import), so authorship is not native — confirm; "Reactions" listed under "What's not Migrated" (Teams migration guide).
[t40] Copy Team / Teams migration support lists: "Reaction" unsupported (×).
[t41] "Likes & reactions" listed as not migrated (MigrationWiz migrated/not-migrated items).
[t42] "Premium Planner plans are not supported due to a limitation of Microsoft Graph API" (Quest KB 4378497).
[t43] Teams support list: "Premium planners are not supported in the migration."
[t44] Dedicated support list for "Microsoft Education Environment to Microsoft Education Environment Migration"; class-specific objects (assignments, grades) not checked (AvePoint support lists).
[t45] Classroom-template teams incl. Class Notebook; PLC/Staff notebooks not supported; EDU and custom-template tenants should contact sales for a playbook (Teams FAQ, BitTitan EDU blog).
[t46] Class, PLC and Staff teams incl. assignments, grades and class notebooks (Teams for Education migration guide).

## Other workloads

Table A:

| Item | Native | ShareGate | Quest ODM | AvePoint Fly | BitTitan |
|---|---|---|---|---|---|
| Power Apps | No | Not documented | Partial [x7] | Yes | Not documented |
| Power Automate | No | Not documented | Partial [x7] | Partial [x3] | Not documented |
| Power BI | No | Not documented | Partial [x4] | No [x9] | Not documented |
| Viva Engage | No | Not documented | Not documented | No [x9] | Not documented |
| Forms | No | No [x10] | No [x11] | Not documented | Not documented |
| Bookings | Not documented | Not documented | Not documented | Not documented | Not documented |
| Intune policies | No | No | Not documented | No [x9] | No |
| Google Workspace source | No | Yes | Not documented | Yes | Yes |
| Licensing model | Per-user / per-100GB licenses | Annual flat subscription per tier | Per source account, tiered + add-ons (quote) | Subscription per user seat/site (quote) | Per-user/per-GB licenses |
| Deployment | Built-in | Desktop app + web planning | SaaS | SaaS | SaaS |
| Required permissions | Org relationship + admin consent | App consent + admin accounts | Consented Entra apps | App profile/service account | Consented apps/connectors |
| Reporting | Partial | Yes | Yes | Yes | Yes |

Table B:

| Item | Cloudiway | CloudM | Saketa | Apps4.Pro |
|---|---|---|---|---|
| Power Apps | Not documented | Not documented | Not documented | Not documented |
| Power Automate | Not documented | Not documented | Not documented | Partial [x1] [x5] |
| Power BI | Not documented | Not documented | Not documented | Partial [x1] [x6] |
| Viva Engage | Not documented | Not documented | Not documented | Yes [x1] [x12] |
| Forms | Not documented | Not documented | Not documented | Yes [x1] [x13] |
| Bookings | Not documented | Not documented | Not documented | Partial [x14] |
| Intune policies | Not documented | Not documented | Not documented | Not documented |
| Google Workspace source | Yes | Yes | No [x2] | Not documented |
| Licensing model | Per-user bundles (published) | Per dest. entity (user/mailbox/100GB shared) | Quote | Annual flat per tier by machine installs |
| Deployment | SaaS | SaaS hosted or self-hosted Windows servers | Desktop app | Browser extension + multi-machine installs |
| Required permissions | Connectors + Entra app (MFA caveats) | Platform connectors | Admin accounts + mappings | Per-workload admin consent/roles (documented) |
| Reporting | Yes | Yes | Yes | Yes |

[x1] Tier quantity caps apply (add-on capacity available): Essentials 50 flows / 10 Power BI reports / 300 forms / 10 Viva Engage communities / 10 Planner Premium plans; Growth 100/25/500/20/25; Enterprise 200/100/2000/50/100 (pricing page).
[x3] Cloud flows (automated, instant, scheduled, templates); desktop and business-process flows unsupported; destination connections must be created in advance by the service account (Power Automate support list + migration process docs).
[x4] Shared workspaces, reports and semantic models (max 1 GB, subject to data-connection type); dashboards, apps, dataflows, pipelines and personal workspaces unsupported; gateways created manually (user guide "What we migrate", KB 4385146).
[x5] Cloud flows with connector/resource auto-mapping, sharing and on/off state; desktop flows, CRM flows, run history and environment creation not migrated (Power Automate migration guide).
[x6] Personal and shared workspaces, reports, datasets, dashboards, refresh schedules and data-source credentials; gateways configured manually; dataflows, apps, paginated reports, scorecards and streaming datasets not migrated (Power BI migration guide).
[x7] Listed in the "AD & Microsoft 365" and "Plus" subscription plans (discovery only in the "Microsoft 365" plan) on the product page; no detailed scope found in the help docs — marketing claim (quest.com/products/on-demand-migration).
[x2] Slack→Teams source documented; Google source not found.
[x9] The tenant-to-tenant migration process lists Viva Engage, Power BI, Stream, Azure Information Protection and Microsoft Intune as "can be migrated: No" (Fly tenant-to-tenant migration process).
[x10] "Microsoft Forms is a Microsoft 365 workspace that ShareGate Migrate currently does not support" (ShareGate help).
[x11] "Microsoft forms are currently not supported by On Demand Migration" (Quest KB 4378229).
[x12] Communities, members, guests (invited), discussions, praise, questions, polls (results as text), replies, likes (other reactions become Like), tags, mentions, files; the target network must already exist (Viva Engage migration guide).
[x13] Forms and responses ("Move forms and responses without rebuilding from scratch"); user and group forms; dedicated Forms migration guide; capped per tier.
[x14] Product page lists Bookings (booking pages, staff, services, schedules, customers, configuration), but no Bookings guide exists in the knowledge base — marketing claim.

## Scale (vendor-documented only)

Table A:

| Item | Native | ShareGate | Quest ODM | AvePoint Fly | BitTitan |
|---|---|---|---|---|---|
| Architecture | Microsoft-run service | Desktop app; N machine activations | SaaS | SaaS | SaaS |
| Throughput figure | None; no SLA [c9] | 1.5 GB/h per mailbox; 16 parallel (app), 128 (PowerShell) [c10] | Not documented | Not documented | Not documented |
| Parallelism | ≤100 users/batch, concurrent batches; ≤4,000 OneDrive/SPO sites queued [c9] | More machines = more throughput [c1] | Not documented | Not documented | 20 concurrent (private chats) [c2] |
| Throttling handling | Service-side | Not documented | Not documented | Noted [c3] | Concurrency tuned to throttling [c2] |
| Delta passes | Partial [c11] | Yes | Partial | Yes | Yes |
| License at scale | Per user / per 100GB | Flat annual — no per-user cost | Per account — linear | Per seat — linear | Per user/GB — linear |

Table B:

| Item | Cloudiway | CloudM | Saketa | Apps4.Pro |
|---|---|---|---|---|
| Architecture | SaaS | SaaS hosted or self-hosted server farm (primary+secondary) [c4] | Desktop app | Browser ext; 1/5/20+ machine installs per tier |
| Parallelism | Not documented | 155 threads hosted; ~20 workers/secondary self-hosted [c5] | "Turbo Mode" (no numbers) | "5×/20× faster" via machines [c6] |
| Throttling handling | Noted [c7] | Not documented | Not documented | Not documented |
| Delta passes | Unlimited (90-day window) [c8] | Unlimited per consumed license | Not documented | Yes (batch + delta) |
| License at scale | Per user — linear | Per user + per-100GB — linear | Quote | Flat per tier — cost fixed by machines, not users |

[c1] "Run multiple machines simultaneously to move more mailboxes faster" (product page); private chats single-machine only.
[c2] Private-chat projects capped at 20 concurrent users, "balances throughput against Microsoft throttling".
[c3] AvePoint blog notes long migration times/throttling for Teams chats.
[c4] Secondary servers add parallel capacity; no CloudM component in the data path.
[c5] Default 20 worker processes/secondary (adjustable); parallel data-types doubles workers per user.
[c6] Tiers sold as 5×/20× faster via machine count.
[c7] Mail guide documents Microsoft throttling behavior.
[c8] Delta passes consumable for 90 days after license consumption per license doc (licenses themselves "never expire" per pricing page — see vendor file).
[c9] Orchestrator FAQ: "orchestrator batches are limited to 100 users. Customers may submit more than one batch to run concurrently"; 4,000 OneDrive + SharePoint sites moving/queued at one time; timing "isn't a service level agreement (SLA)" and depends on "overall service traffic". OneDrive, chats and meetings start only after the mailbox has cut over.
[c10] ShareGate Copy mailboxes limitations + mailbox blog: max 1.5 GB/h per mailbox; 16 mailboxes in parallel in the app (~24 GB/h), up to 128 with PowerShell (~72 GB/h); more machines add parallel copies. Archive and group mailboxes use EWS (throttling; EWS blocked by default from 2026-10-01, shut down 2027-04-01).
[c11] Mailboxes sync continuously until cutover; OneDrive/SharePoint are one-time moves with no incremental passes.
