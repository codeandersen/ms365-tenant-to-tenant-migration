# Apps4.Pro Migration Manager (JiJi Technologies)

Checked: 2026-12-08

Apps4.Pro Migration Manager is a web-based extension app (Edge/Chrome, any OS)
covering an unusually broad M365 workload list: Exchange mailboxes+archives,
OneDrive, SharePoint, Teams (+ chats incl. shared channels), Planner
(incl. **Planner Premium**), Viva Engage, Forms, Power Automate, Power BI,
Bookings, and Teams EDU.

## Licensing model

Annual subscription per tier by **machine installations**, unlimited data/
users/items: Essentials $5,995 (1 machine), Growth $8,995 (5 machines),
Enterprise $17,995 (20+ machines). Secondary workloads (Viva Engage, Forms,
Power Automate, Power BI, Planner Premium) have per-tier quantity caps with
add-on capacity available. Caps per tier (pricing page): Essentials 50 flows / 10 Power BI reports / 300 forms / 10 Viva Engage communities / 10 Planner Premium plans; Growth 100 / 25 / 500 / 20 / 25; Enterprise 200 / 100 / 2,000 / 50 / 100. 15-day trial.
<https://apps4.pro/pricing/>, <https://support.apps4.pro/knowledge-base/pricing-and-licensing>

## Deployment / prerequisites

Browser extension app; multi-machine installs for parallelism (tier-based).
Per-workload admin-consent/role requirements documented: Teams migration uses
delegated permissions and the **source connector account must be owner and
member of every team** it migrates (owner of teams with private/shared
channels); Planner needs User Administrator + plan membership; Power Automate
needs Power Platform Administrator plus site admin / team, group and plan
membership / OneDrive secondary admin / Exchange impersonation for resource
mapping; Power BI needs Fabric Administrator.
<https://support.apps4.pro/knowledge-base/roles-licenses>

## What moves (vendor-documented)

| Workload | Coverage | Notes / limits |
|---|---|---|
| Mailboxes + archives | Yes | "Move mailboxes, archives, calendars, and shared mailboxes" (product page). |
| OneDrive | Yes | Files/folders; attachments for chats land in OneDrive. |
| SharePoint | Yes | Sites, libraries, permissions, content structure, term groups (needs Term Store admin). |
| Teams structure + all channel types | Yes | Standard, private **and shared channels** incl. shared-channel membership + linked sites; "no limitations on number of teams, channels, conversations, permissions, OneNote files, tabs". |
| Channel conversations | Partial | All history ("no limitations"), as individual conversations or an HTML file; inline images/GIFs/praises/approvals/stickers, code snippets, tables, attachments; @mentions, important flag, announcements and pinned as text. **Reactions and reply settings are not migrated.** Posted with the delegated `ChannelMessage.Send` permission plus a configurable conversation prefix — no import API, so authorship is not native (confirm). |
| 1:1 / group / meeting chats | Partial | Full history with optional start date, delta passes. "Source Username, Message Original Posted Date Time (Supported as a HTML)" — **sender and time are text, not native metadata**; attachments and inline images as links (not in the Shared tab); mentions as text; stickers/emoji/GIF; external participants and mapped guests. Not migrated: self-chat, chats initiated by external users. Reactions not listed. |
| Planner | Yes | Plans, buckets, tasks (titles/assignments/labels/progress/dates/descriptions/checklists/attachments/comments with author+timestamp); **Planner Premium** (sprints, dependencies, goals, sub-tasks, %complete, effort). |
| OneNote / Wiki / tabs | Yes | OneNote, Wiki, Planner, Word/Excel/PowerPoint/PDF/website tabs listed. |
| Power Automate | Partial (capped) | Cloud flows incl. sharing with users/groups, environments, connector migration, on/off state, auto-mapping of sites/lists/teams/plans/mailbox folders; **not** desktop flows, CRM flows, run history, environment creation. |
| Power BI | Partial (capped) | Personal and shared workspaces, reports, datasets (semantic models), dashboards, refresh schedules, data-source credentials, permissions; gateways configured manually; **not** dataflows, apps, paginated reports, scorecards, streaming datasets. |
| Viva Engage | Yes (capped) | Communities, members, guests (invited), discussions, praise, questions, polls (results as text), replies, likes (other reactions become "Like"), tags, mentions, group files; the target network must already exist (<https://support.apps4.pro/knowledge-base/microsoft-yammer-tenant-to-tenant-migration-guide>). |
| Forms | Yes (capped) | Forms and responses, user and group forms; dedicated Forms migration guide (<https://support.apps4.pro/knowledge-base/what-gets-migrated>). |
| Bookings | Partial | Listed on the product page (booking pages, staff, services, schedules, customers, configuration); no Bookings guide in the knowledge base — marketing claim (<https://apps4.pro/migration-manager>). |
| Teams for Education | Yes | Classes, assignments, grades, OneNote class notebooks. |
| Guests/external | Partial | Guests migrate if mapped to equivalent target guest; external-initiated chats excluded. |
| Incremental / delta | Partial | "Batch migration and delta passes" for Teams and chats, but the Teams incremental pass skips site structure (title, navigation, columns, sub-sites), site permissions, lists and their settings, library settings, web parts, workflows, new plan tabs and changes to existing tasks. |
| Google source | Not documented | M365↔M365 focus in fetched docs. |
| Identity objects | Partial | Mapping tables for address conversion; no AD sync. |
| Reporting | Yes | Migration reports; error handling per docs. |

## Scaling

- **Architecture**: browser extension app; scaling = more machine installs
  (1/5/20+ per tier — explicitly sold as 5×/20× faster).
- **Parallelism**: "Parallel Processing Across Multiple Machines" (Growth+).
- **Delta**: batch migration + delta passes documented.
- **Licensing at scale**: flat per-tier unlimited data — cost does not scale
  with users, only with machine count; attractive model for large user counts
  but throughput bound by machine installs.
- **Support**: Basic → Priority → Enterprise-grade SLA tiers.
- Sources: pricing/licensing pages above.

## Sources

- Product page: <https://apps4.pro/migration-manager>
- Teams migration guide (scope + "no limitations" claims): <https://support.apps4.pro/knowledge-base/microsoft-teams-migration-guide>
- Teams migration product page: <https://apps4.pro/migration/microsoft-teams-migration>
- Planner migration (incl. Premium): <https://apps4.pro/migration/microsoft-planner-migration>
- User manual (PDF): <https://cdn.jijitechnologies.com/docs/apps4pro-migration-manager-user-manual.pdf>
- Pricing/licensing: <https://apps4.pro/pricing/>, <https://support.apps4.pro/knowledge-base/pricing-and-licensing>
- Roles/licenses per workload: <https://support.apps4.pro/knowledge-base/roles-licenses>
- Private chat guide: <https://support.apps4.pro/knowledge-base/microsoft-teams-private-chat-migration-guide>
- What gets migrated (all workloads): <https://support.apps4.pro/knowledge-base/what-gets-migrated>
- Power Automate guide: <https://support.apps4.pro/knowledge-base/power-automate-migration-guide>
- Power BI guide: <https://support.apps4.pro/knowledge-base/microsoft-powerbi-migration-guide>
- Viva Engage guide: <https://support.apps4.pro/knowledge-base/microsoft-yammer-tenant-to-tenant-migration-guide>

## Open points to confirm

- "No limitations" marketing claims vs. real throttling behavior at scale.
- Whether channel posts and chats can be posted as the original author with native timestamps (import API) or only with author/time as text.
- Effort of adding the connector account as owner/member of every team at scale.
- Holds/litigation-hold handling; mailbox rules; mail coexistence.
- Public folders.
