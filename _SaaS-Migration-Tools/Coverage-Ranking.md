# Coverage and fidelity ranking

Checked: 2026-12-08

This file ranks the tools in this folder on two separate axes:

- **Breadth**: how many workloads and object types the vendor documents that it moves.
- **Fidelity**: how faithfully the most visible collaboration data lands in the target: channel posts, private chats, Planner, Power Automate and Power BI.

A tool can be wide but shallow, for example when it moves every chat but posts them as the migration account with the original author as text. Read both scores together, and never read either one as a recommendation. Both scores rest only on public vendor documentation as of the check date. "Not documented" scores 0 and does **not** mean "No". Ask the vendor about those cells (see [Vendor-Questions.md](Vendor-Questions.md)), and pilot test every workload you rely on.

## Method

- **Scoring:** Yes = 1, Partial = 0.5, No and Not documented = 0. "Not documented" is also counted separately, because a high count means the score is uncertain rather than low.
- **Breadth:** Computed from every workload row in [Capability-Matrix.md](Capability-Matrix.md) (groups Identity, Exchange, OneDrive, SharePoint, Teams and Other workloads), excluding the rows *Licensing model*, *Deployment* and *Required permissions* and the whole *Scale* group. That leaves 60 rows. The numbers below were computed from the matrix on the check date. Recompute them whenever the matrix changes.
- **Fidelity:** Computed from the 16 criteria in the fidelity matrix below. They were checked against vendor help and KB pages first and marketing pages last. A marketing claim without help-page support counts as Partial at most.
- **Matrix granularity:** Every Microsoft 365 workload that any vendor in this folder documents has its own row, including Planner Premium, Teams for Education, Viva Engage, Forms and Bookings. Large workloads such as Exchange still have more rows than small ones, so read the per-group columns, not only the total.

## Overall

| Tool | Breadth (of 60) | Identity (8) | Exchange (12) | OneDrive (5) | SharePoint (10) | Teams (16) | Other workloads (9) | Breadth Not documented | Fidelity (of 16) | Fidelity Not documented |
|---|---|---|---|---|---|---|---|---|---|---|
| ShareGate | 35 | 5 | 8 | 4 | 8 | 8 | 2 | 12 | 6 | 3 |
| Apps4.Pro | 31.5 | 2.5 | 4.5 | 3 | 4 | 13 | 4.5 | 19 | 7.5 | 4 |
| Cloudiway | 31 | 4.5 | 10 | 3 | 4 | 7.5 | 2 | 24 | 7.5 | 7 |
| Quest ODM | 30 | 6.5 | 8.5 | 2 | 3 | 7.5 | 2.5 | 22 | 10 [f1] | 4 |
| BitTitan | 29.5 | 1.5 | 8 | 4 | 7 | 7 | 2 | 17 | 2 | 11 |
| AvePoint Fly | 29 | 5 | 8.5 | 3 | 4 | 5 | 3.5 | 23 | 6 | 5 |
| CloudM | 21 | 2.5 | 5 | 2.5 | 3.5 | 5.5 | 2 | 31 | 4.5 | 9 |
| Native | 18 | 2.5 | 6.5 | 2.5 | 4 | 2 | 0.5 | 4 | 4 | 1 |
| Saketa | 15.5 | 2 | 0 | 0 | 5.5 | 7 | 1 | 38 | 2.5 | 12 |

**Collaboration breadth (Teams + Other workloads, 25 rows):** Apps4.Pro 17.5, ShareGate 10, Quest 10, Cloudiway 9.5, BitTitan 9, AvePoint 8.5, Saketa 8, CloudM 7.5, Native 2.5.

[f1] Quest's fidelity score assumes its **Import-API mode** (KB 4383714). In the standard Graph mode, messages are posted by the Migration Service account with author and time as text, and reactions are lost, which scores roughly like ShareGate on channels.

### What the numbers say

- **Widest overall:** ShareGate, followed by Apps4.Pro, Cloudiway, Quest, BitTitan and AvePoint, which are close together. ShareGate also has the fewest "Not documented" cells among the third-party tools, so its score is the most certain.
- **Widest on Teams and the niche workloads:** Apps4.Pro. It documents shared channels, meeting chats, Planner Premium, Teams for Education (classes, assignments, grades), Power Automate, Power BI, Forms and Viva Engage, and lists Bookings on its product page. It is thin on documented Exchange and identity detail, and secondary workloads are capped per tier (see [Apps4Pro-Migration-Manager.md](Apps4Pro-Migration-Manager.md)).
- **Most faithful conversations:** Quest in Import-API mode, then Cloudiway and Apps4.Pro.
  - Quest and Cloudiway both use Microsoft's Teams import API, which keeps the original author and timestamp.
  - Apps4.Pro moves the most history, but documents the author and time of chats as HTML text, and does not migrate channel reactions.
  - ShareGate keeps the original sender in private chats, but turns every chat into a group chat, and channel posts are live only for the newest 50 (500 with PowerShell).
- **Microsoft native** is narrow but faithful where it works: private chats stay under the original sender, and 1:1 chats stay 1:1. It moves no channels, Planner or Power Platform.

## Fidelity matrix

Criteria:
- **Channel posts (1-6):** 1 full history as real posts (not only an HTML archive or the newest N) · 2 original author is the native sender · 3 original timestamp is the message's own time · 4 reply threads preserved · 5 reactions · 6 attachments and inline images work.
- **Private chats, 1:1/group/meeting (7-13):** 7 full history live · 8 original sender · 9 original timestamp · 10 chat type preserved (1:1 stays 1:1) · 11 attachments inline in the chat · 12 reactions · 13 guests and external participants.
- **Other (14-16):** 14 Planner content incl. comments and attachments · 15 Power Automate flows work without a rebuild · 16 Power BI reports, models and refresh.

| # | Criterion | Native | ShareGate | Quest ODM | AvePoint Fly | BitTitan | Cloudiway | CloudM | Saketa | Apps4.Pro |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | Channel: full history live | No [n1] | Partial [s1] | Yes [q1] | Yes [a1] | Partial [b1] | Partial [c1] | Yes [m1] | Not documented | Yes [p1] |
| 2 | Channel: original author | No | Partial [s1] | Yes [q1] | Not documented | Not documented | Yes [c1] | Not documented | Not documented | Partial [p1] |
| 3 | Channel: original timestamp | No | Partial [s1] | Yes [q1] | Not documented | Not documented | Yes [c1] | Yes [m1] | Not documented | Not documented |
| 4 | Channel: reply threads | No | Partial [s1] | Not documented | Yes [a1] | Yes [b1] | Not documented | Yes [m1] | Yes [k1] | Not documented |
| 5 | Channel: reactions | No | No [s1] | Yes [q1] | No [a1] | No [b1] | Not documented | No [m1] | Partial [k1] | No [p1] |
| 6 | Channel: attachments / inline images | No | Partial [s1] | Yes [q2] | Partial [a1] | No [b1] | Not documented | Partial [m1] | Partial [k1] | Yes [p1] |
| 7 | Chat: full history live | Yes [n2] | Yes [s2] | Yes [q3] | Yes [a3] | Partial [b2] | Partial [c2] | Partial [m2] | Not documented | Yes [p2] |
| 8 | Chat: original sender | Yes [n2] | Yes [s2] | Yes [q1] | Partial [a2] | Not documented | Yes [c2] | Not documented | Not documented | Partial [p2] |
| 9 | Chat: original timestamp | Not documented [n2] | Not documented | Yes [q1] | Not documented | Not documented | Yes [c2] | Not documented | Not documented | Partial [p2] |
| 10 | Chat: 1:1 stays 1:1 | Yes [n2] | No [s2] | No [q4] | No [a2] | Not documented | Not documented | Not documented | Not documented | Not documented |
| 11 | Chat: attachments inline | Partial [n2] | No [s2] | Not documented | Partial [a2] | Not documented | Yes [c2] | Not documented | Not documented | Partial [p2] |
| 12 | Chat: reactions | No [n2] | Partial [s2] | Yes [q1] | Not documented | Not documented | Yes [c2] | Not documented | Not documented | Not documented |
| 13 | Chat: guests / external | Partial [n2] | Partial [s2] | Partial [q3] | Partial [a2] | Not documented | Not documented | Not documented | Not documented | Partial [p2] |
| 14 | Planner incl. comments/attachments | No | Partial [s3] | Not documented [q5] | Partial [a1] | Not documented | Partial [c3] | Partial [m3] | Partial [k1] | Yes [p3] |
| 15 | Power Automate without rebuild | No | Not documented | Not documented | Partial [a4] | Not documented | Not documented | Not documented | Not documented | Partial [p4] |
| 16 | Power BI reports/models/refresh | No | Not documented | Partial [q6] | Not documented | Not documented | Not documented | Not documented | Not documented | Partial [p5] |
| | **Channel subtotal (6)** | 0 | 2.5 | 5 | 2.5 | 1.5 | 2.5 | 3.5 | 2 | 2.5 |
| | **Chat subtotal (7)** | 4 | 3 | 4.5 | 2.5 | 0.5 | 4.5 | 0.5 | 0 | 3 |
| | **Other subtotal (3)** | 0 | 0.5 | 0.5 | 1 | 0 | 0.5 | 0.5 | 0.5 | 2 |
| | **Fidelity total (16)** | 4 | 6 | 10 | 6 | 2 | 7.5 | 4.5 | 2.5 | 7.5 |

### Notes and sources

**Microsoft native**
- [n1] Migration Orchestrator does not move teams or channels ("doesn't migrate shared data, such as Teams and Channels"). <https://learn.microsoft.com/en-us/microsoft-365/migration/migration-orchestrator-1-overview>
- [n2] Chats stay under the target identities of the original participants, and new 1:1 chats are created per user pair. Not migrated:
  - reactions
  - apps and polls
  - self-chats
  - chats created by external users
  - messages over 4 MB
  - hosted attachments other than jpg/jpeg/png

  Learn does not explicitly state that the original timestamp is kept, so verify it in the pilot. <https://learn.microsoft.com/en-us/microsoft-365/migration/migration-orchestrator-7-end-user-exp>

**ShareGate**
- [s1] Channel posts:
  - The 50 most recent conversations go to Posts (500 with PowerShell), and the rest to an HTML "Message history" tab.
  - Each conversation carries a disclaimer with the migration account. Replies are merged into one reply, with author and timestamp inline.
  - Reactions are not migrated.
  - Reference attachments become links, and copy/pasted images are not viewable.

  <https://help.sharegate.com/en/articles/10236201-copy-teams-limitations>
- [s2] Private chats:
  - Copied "with their full history under the original senders", but "All chats are created as group chats".
  - File attachments are not copied.
  - Custom reactions are unsupported.
  - Deleted, external and guest authors are posted as "Unknown user".

  <https://help.sharegate.com/en/articles/17349730-copy-private-chats-limitations>
- [s3] Planner is supported, with a dedicated limitations article. Comment and attachment detail is not confirmed in the fetched pages. <https://sharegate.com/solutions/microsoft-teams-migration>

**Quest On Demand Migration**
- [q1] Import-API mode posts as the original author with the original timestamp and keeps reactions (up to 250 per post), for channel posts and private/group chats. In standard mode, the Migration Service account is the author, author and time are text, and reaction emojis are not migrated. <https://support.quest.com/on-demand-migration/kb/4383714/teams-migration-mode-import-api-for-conversations-across-teams-channels-chats>
- [q2] "Migrate or merge all conversations (including inline content)". <https://support.quest.com/technical-documents/on-demand-migration/current/user-guide/15>
- [q3] Chats can be migrated to live chat (all or a subset), and remigration adds new messages. Messages by external users are posted by the service account. <https://support.quest.com/technical-documents/on-demand-migration/current/user-guide/19>
- [q4] "Private one-to-one chats are converted into group chats in the target" (documented for the standard mechanism). <https://support.quest.com/on-demand-migration/kb/4348257/odmt-can-odm-migrate-teams-chats-as-already-read-in-the-target>
- [q5] The Planner tab cannot be recreated, and migration of plan content is not explicitly confirmed. <https://support.quest.com/zh-cn/on-demand-migration/kb/4375730/team-tabs-for-sharepoint-onenote-and-planner-are-unable-to-be-created-and-configured>
- [q6] Power BI:
  - Supported: shared workspaces, reports and semantic models (max 1 GB, depending on the source data-connection type).
  - Unsupported: dashboards, apps, dataflows, pipelines and personal workspaces.
  - Gateways must be created manually.

  <https://support.quest.com/on-demand-migration/kb/4385146/know-before-you-move-power-bi-migration-with-on-demand-migration>

**AvePoint Fly**
- [a1] Teams support list:
  - Conversations are posted as messages and/or an HTML file.
  - Replies are supported. Reactions and pins are unsupported.
  - A conversation with more than 10 attachments goes to HTML.
  - Planner is "Partially Supported", and Premium plans are unsupported.

  The original author and timestamp are not stated. <https://guide.cdn.sharepointguild.com/avepoint/fly-support-lists/microsoft-teams-migration/migration-to-microsoft-teams/microsoft-365-commercial-environment-to-microsoft-365-commercial-environment-migration.html>
- [a2] Teams Chat support list:
  - One-on-one and meeting chats become group chats.
  - External chats are unsupported.
  - Attachments are kept only from the "Microsoft Teams Chat Files" folder.
  - A chat-message row says messages are "merged and posted by the delegated app profile's consent user".

  <https://guide.cdn.sharepointguild.com/avepoint/fly-support-lists/microsoft-teams-chat-migration.html>
- [a3] Chat scope is "everything or … a particular date range", in Advanced mode (live) or Archival mode (vendor blog). <https://www.avepoint.com/blog/migrate/migrate-teams-chats-in-t2t-migrations>
- [a4] Cloud flows are supported. Desktop and business-process flows are unsupported. Destination connections must be created in advance by the service account. <https://guide.cdn.sharepointguild.com/avepoint/fly-support-lists/power-platform-migration/supported-and-unsupported-object-types-for-power-automate-flows.html>

**BitTitan MigrationWiz**
- [b1] Channels:
  - 60 messages per team are live, and the rest is downloadable HTML.
  - Root messages and replies are kept.
  - Not migrated: likes and reactions, inline images and stickers, file links and previews.

  <https://help.bittitan.com/hc/en-us/articles/360041736314-MigrationWiz-Migrated-and-Not-Migrated-Items>
- [b2] Private chats: only the last 30 days are rehydrated, and the rest goes to an HTML history file. Tags, mentions and deleted messages are not migrated. Private chat migration is in preview. <https://help.bittitan.com/hc/en-us/articles/25603590557979-Teams-Private-Chat-Migration-Guide>

**Cloudiway**
- [c1] The Teams import API keeps the "original creator and timestamp", up to 1,000 posts per channel, with older posts as HTML. Private channels are migrated with standard APIs after import mode closes. <https://help.cloudiway.com/article/microsoft-teams-import-apis/>
- [c2] 1:1 chats:
  - The 100 most recent messages are injected as native Teams messages, with original timestamps, sender, attachments, inline images, emojis and reactions.
  - Up to 1,000 more per chat go to an HTML archive in OneDrive.
  - Group chats are not documented.

  <https://help.cloudiway.com/article/one-one-chat-messages-migration-teams/>
- [c3] Planner tasks keep titles, buckets, assignees, due dates, labels, checklists and attachments. Comments are not listed. <https://cloudiway.com/documentation/cross-tenant-microsoft-teams-migration-guide/>

**CloudM Migrate**
- [m1] Direct Mode:
  - Keeps: the original created time, the reply chain, inline images, @mentions and file links.
  - Out of scope: reactions, emojis, stickers, rich text, videos, code snippets, private and shared channels.

  <https://support.cloudm.io/hc/en-us/articles/15656497371292-Migrating-Microsoft-Teams-to-Microsoft-Teams>
- [m2] Only up to the 10 most recent private-chat messages are rehydrated into Teams. Older messages are archived into the user's mailbox. <https://support.cloudm.io/hc/en-us/articles/15591594857116-Migrating-Microsoft-365-Users-to-Microsoft-365-Users>
- [m3] "Migrate Teams Planner" (plans, buckets, tasks) runs in the finalization phase. <https://support.cloudm.io/hc/en-us/articles/14390797921564-Microsoft-365-Source-Settings>

**Saketa Migrator**
- [k1] Messages, replies, mentions and metadata migrate, and Planner is supported (release notes). Reactions and attachments are listed only in a vendor blog. <https://saketa.com/migrator-release-notes>, <http://saketa.com/blog/microsoft-teams-migration-using-saketa/>

**Apps4.Pro Migration Manager**
- [p1] Channels:
  - All conversations ("no limitations"), as individual conversations or an HTML file, including images, files and videos.
  - "Reactions" is listed under "What's not Migrated".
  - Posts use the delegated `ChannelMessage.Send` permission with a conversation prefix (no import API), so the author is scored Partial. This is our inference, so confirm it with the vendor.

  <https://support.apps4.pro/knowledge-base/microsoft-teams-migration-guide>
- [p2] Private chats:
  - Full history with an optional start date.
  - "Source Username, Message Original Posted Date Time (Supported as a HTML)".
  - Attachments and inline images are migrated as links.
  - External participants and mapped guests are included. Self-chats and chats initiated by external users are excluded.
  - Reactions are not listed.

  <https://support.apps4.pro/knowledge-base/microsoft-teams-private-chat-migration-guide>
- [p3] Planner and Planner Premium: comments with author and timestamp, attachments, checklists, sprints and dependencies. <https://apps4.pro/migration/microsoft-planner-migration>
- [p4] Cloud flows with connector and resource auto-mapping. Desktop flows, CRM flows and run history are not migrated. Capped per tier. <https://support.apps4.pro/knowledge-base/power-automate-migration-guide>
- [p5] Power BI:
  - Migrated: personal and shared workspaces, reports, datasets, dashboards, refresh schedules and credentials.
  - Gateways must be configured manually.
  - Not migrated: dataflows, apps and paginated reports.
  - Capped per tier.

  <https://support.apps4.pro/knowledge-base/microsoft-powerbi-migration-guide>

## Only tool that documents...

Among the tools in this folder, as of the check date:

| Capability | Only documented by |
|---|---|
| Shared channels incl. membership | Apps4.Pro |
| Planner Premium (sprints, dependencies, goals) | Apps4.Pro |
| Forms, Viva Engage, Bookings (Bookings: product page only) | Apps4.Pro |
| Teams for Education incl. assignments and grades | Apps4.Pro (BitTitan and AvePoint document class teams with limits) |
| Power Apps (with a detailed support list) | AvePoint Fly |
| On-prem AD migration + directory sync / coexistence | Quest ODM |
| Native authorship and timestamps on **both** channel posts and private chats | Quest ODM (Import-API mode); Cloudiway documents it for channel posts and 1:1 chats |
| 1:1 chats stay 1:1 | Microsoft native |

Power BI is documented by Quest and Apps4.Pro, and Power Automate by AvePoint and Apps4.Pro (Quest lists Power Automate and Power Apps in its higher subscription plans without detailed scope), each with different scope (see [q6], [p4], [p5], [a4]).

## How to use this

1. **Start from the customer's inventory, not from the ranking.** Count what is actually in use: teams and channels, chat activity, Planner plans, flows, Power BI reports, Forms and Viva Engage communities. A tool's lead on a workload the customer doesn't use is irrelevant.
2. **Weigh fidelity for the workloads users see every day.** For most users that means chats and channel posts. "Moves all chats" with the author as text is a different user experience from native authorship with a 100-message cut-off.
3. **Check the caps and licensing of the niche workloads.** A wide tool can still need add-on capacity, for example the Apps4.Pro tier caps on flows and Power BI reports.
4. **Combine tools per workload when it helps,** but give each workload exactly one owner (see [README.md](README.md)).
5. **Pilot test** every workload you depend on with real data, and compare the result with the source.

**Example: a Teams-heavy project** with many active teams, shared channels and Planner. Apps4.Pro, Quest (Import-API mode) and Cloudiway lead on collaboration breadth and fidelity. ShareGate is the most complete overall, but has the HTML/50-post channel model and turns chats into group chats.

**Example: a mail-heavy project** with little Teams use. Breadth on Exchange matters more:
- Cloudiway 10, Quest and AvePoint 8.5, ShareGate and BitTitan 8, native 6.5 (of 12).
- Native is often enough if holds and archives are within its limits (see [Microsoft-Native.md](Microsoft-Native.md)).
