# ShareGate Migrate

Checked: 2026-12-08

ShareGate Migrate is a desktop migration app (with a web planning workspace)
covering Exchange Online, SharePoint, OneDrive, Teams, Entra ID, file shares,
Google Workspace and Box. Tenant-to-tenant is a first-class scenario.

## Licensing model

Annual subscription per plan tier, unlimited users/data per tier; priced by
machine activations. Published prices: Essentials Mailbox / Essentials Files
from $5,995/yr, Pro $9,995/yr, Ultimate quote. Private chats require Pro or
Ultimate.
<https://sharegate.com/pricing>, <https://help.sharegate.com/en/articles/17154235-get-started-with-sharegate>, <https://help.sharegate.com/en/articles/17349730-copy-private-chats-limitations>

## Deployment / prerequisites

Windows desktop app (N machine activations per plan) plus ShareGate web app for
planning/discovery. For tenant-to-tenant the T2T page states users "must be
cloud accounts, not synced from an on-premises Active Directory" and mailboxes
"must be in Exchange Online" — the exact sentence reads "users must be cloud
accounts, not synced from an on-premises Active Directory"; scope of that
requirement (all objects vs. the accounts being migrated) is ambiguous —
confirm with ShareGate for hybrid source tenants.
<https://sharegate.com/solutions/tenant-to-tenant-migration>

## What moves (vendor-documented)

| Workload | Coverage | Notes / limits |
|---|---|---|
| User / shared / resource / M365 Group / in-place archive mailboxes | Yes | User, shared, room, equipment, M365 Group **and in-place archive** mailboxes (vendor blog); archive content migrates alongside primary or later via incremental. |
| Mailbox rules | Yes | "Server-side rules — maintain user rules such as redirecting or blocking messages" (vendor blog). |
| Mailboxes on hold | Partial | "Mailbox rules and Litigation Hold settings come along too" (vendor blog) — whether held *content* / Recoverable Items migrate is not stated; vendor question. |
| Calendar / recurring meetings | Yes | Recurring meetings recreated as series; optional new Teams meeting links at destination (vendor blog). |
| Encrypted email | Partial | Encrypted messages copy but cannot be read/decrypted at destination. |
| Folder permissions | No | Folder-level mailbox permissions are not migrated. |
| Public folders | No | Not supported. |
| Mail coexistence | Partial | Built-in mail coexistence = forwards mail sent to old addresses (one-way source→target). |
| Incremental | Yes | Incremental copies supported (per workload); private-chat incremental only from the same machine that ran the first pass. |
| SharePoint sites / OneDrive | Yes | Sites, lists, libraries, permissions, versions (version limits configurable). |
| Sensitivity labels | Yes (Pro) | Microsoft Purview sensitivity label migration listed in Pro plan. |
| Teams structure, standard + private channels | Yes | Team settings, channels, conversations, files. |
| Channel conversations | Partial | 50 most recent posts land live in the Posts tab; older posts land in a Message history tab with authors/timestamps; PowerShell (Pro/Ultimate) raises the live count to 500 (product page). |
| Shared channels | No | Explicitly not supported. |
| Channel tabs (Power BI, Forms, Whiteboard…) | Partial | Microsoft tabs like Yammer, Power BI, Stream, Forms, Whiteboard only work within the same tenant — not T2T; Wiki/Flow tabs unsupported; third-party tabs copy but need reconnecting (product page FAQ). |
| Teams apps | Partial | Teams App Store apps migrate (listed under "Everything we migrate"); **custom apps not supported** (product page FAQ + limitations article). |
| OneNote | Yes | Listed under "Everything we migrate" (product page). |
| Public-channel members | Partial | Members/owners follow private channels; public channels need members re-added (product page). |
| Renamed "General" channel | Partial | A renamed General channel creates a second channel at destination. |
| Custom Teams apps | No | Custom apps not migrated. |
| Planner | Partial | Dedicated Planner support/limitations article exists; buckets/tasks migrate with documented gaps (see limitations article). |
| 1:1 / group / meeting chats | Partial | "One-on-one, group, and meeting chats are copied with their full history under the original senders" — but **all chats are created as group chats**; every chat member must be mapped or the chat is skipped; no file attachments, no bot/app messages, no deleted messages, read status not kept, custom reactions unsupported; must run from a single machine (incremental same-machine only). Pro/Ultimate. |
| Entra ID (users/groups/guests/DLs) | Yes (Pro) | Vendor blog: "ShareGate copies Entra ID users, guest users, security groups, Microsoft 365 groups, distribution lists, and group memberships." |
| Devices | No | Device migration on the roadmap (Ultimate mentions "coming soon"). |
| Google Workspace / Box | Yes | Listed Pro sources. |
| Power Platform / Power BI | Not documented | No T2T Power Apps/Power Automate/Power BI migration found in ShareGate docs. |
| Reporting | Yes | Migration planning, validation and reporting built into the app. |
| Forms | No | "Microsoft Forms is a Microsoft 365 workspace that ShareGate Migrate currently does not support" (<https://help.sharegate.com/en/articles/10236515-microsoft-forms>). |
| Viva Engage / Bookings / Planner Premium / Teams for Education | Not documented | Not found in ShareGate help or pricing pages. |

## Key limitation articles

- Teams limitations: <https://help.sharegate.com/en/articles/10236201-copy-teams-limitations>
- Private chats limitations: <https://help.sharegate.com/en/articles/17349730-copy-private-chats-limitations>
- Mailbox limitations: <https://help.sharegate.com/en/articles/17193066-copy-mailboxes-limitations>
- Planner limitations: <https://help.sharegate.com/en/articles/10316048-copy-planner-plans-limitations>
- Mailbox migration blog (vendor blog): <https://sharegate.com/blog/microsoft-365-tenant-to-tenant-mailbox-migration-with-sharegate>
- T2T tools comparison blog (vendor blog): <https://sharegate.com/blog/microsoft-365-tenant-to-tenant-migration-tools>
- Teams migration product page: <https://sharegate.com/solutions/microsoft-teams-migration>
- Copy mailboxes limitations: <https://help.sharegate.com/en/articles/10236222-copy-mailboxes-limitations>
- Mailbox migration blog (throughput): <https://sharegate.com/blog/mailbox-migration>
- EWS change and impact: <https://help.sharegate.com/en/articles/14136599-microsoft-exchange-web-services-ews-change-and-impact-on-mailbox-migrations>
- EWS throttling increase: <https://help.sharegate.com/en/articles/15351056-request-an-ews-throttling-policy-increase-from-microsoft>

## Scaling

- **Throughput**: "The maximum migration speed of a single mailbox is 1.5
  gigabytes of data per hour"; keep each run under 800,000 items combined
  (Copy mailboxes limitations). In the app 16 mailboxes copy in parallel (up
  to ~24 GB/h); with PowerShell up to 128 (~72 GB/h); more machines add
  parallel copies but do not speed up a single mailbox (mailbox blog). These
  are vendor maxima — Microsoft throttling in either tenant lowers them.
- **EWS dependency**: archive and group mailbox copies use EWS. EWS throttling
  can be raised temporarily by a Microsoft service request in both tenants;
  Microsoft blocks EWS by default from 2026-10-01 and shuts it down on
  2027-04-01 — ShareGate must be on the EWS allow list in both tenants, and
  Kiosk/F1/F3 mailboxes need a license change. Ask ShareGate how archives
  migrate after 2027-04-01.
- **Architecture**: Windows desktop app; plan tiers buy machine activations
  (1 / 5 / 20+) — "Run multiple machines simultaneously to move more mailboxes
  faster" (product page).
- **Parallelism**: bounded by activations; **private chats must run from a
  single machine** (incremental same-machine only).
- **Delta**: incremental copies per workload.
- **Licensing at scale**: flat annual fee, unlimited users/data — cost does
  not grow with tenant size; throughput does (more activations = more cost or
  a higher tier).
- Sources: pricing/get-started/product pages above.

## Open points to confirm with vendor

- Exact meaning of the "cloud accounts, not synced from on-prem AD" requirement for hybrid sources.
- Auto-expanding archive handling (in-place archive is confirmed; aux-archive specifics not found).
- Whether held mailbox *content* / Recoverable Items migrate (only "Litigation Hold settings come along" is stated).
- Retention labels vs. sensitivity labels (sensitivity labels are a listed Pro feature; retention labels not found).
