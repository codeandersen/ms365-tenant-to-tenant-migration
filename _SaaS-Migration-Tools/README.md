# SaaS migration tools — vendor-neutral capability notes

Checked: 2026-12-08

This folder compares commercial and native Microsoft 365 tenant-to-tenant
migration tools so a project can pick a tool (or a combination) with eyes open.
It answers: *what does each vendor actually document that their tool moves?*

## Method

- Every capability claim comes from the **vendor's own documentation / help
  center / product page** (or Microsoft Learn for the native tools). Third-party
  comparisons were used only as leads, never as the sole source.
- Each vendor file carries the exact source URL per claim; the matrix points
  back to those files.
- Legend used in the matrix: **Yes** · **Partial** (limit explained in a
  footnote) · **No** (vendor documents it as unsupported) · **Not documented**
  (not found — never guessed).
- Every file shows **"Checked: 2026-12-03"** at the top. Vendor docs change —
  re-check before relying on a specific cell.
- Pricing is recorded as licensing **model** only (per user / per GB /
  subscription / bundle). Published list prices are quoted where they exist;
  otherwise "quote".
- **Confirm with the vendor before purchase.** "Not documented" means "not in
  public docs", not "unsupported" — the vendor's pre-sales answer is the
  tiebreaker.

## Files

| File | Contents |
|---|---|
| [Capability-Matrix.md](Capability-Matrix.md) | One table per workload group (Identity, Exchange, OneDrive, SharePoint, Teams, Other), plus Scale; all options side by side. |
| [Coverage-Ranking.md](Coverage-Ranking.md) | Scores every tool on breadth (how much it moves) and fidelity (how faithfully channel posts, chats, Planner and Power Platform land), with sources. |
| [Microsoft-Native.md](Microsoft-Native.md) | Orchestrator + cross-tenant mailbox/OneDrive/SharePoint — the baseline (paid per-user license). |
| [ShareGate.md](ShareGate.md) | ShareGate Migrate (desktop + web planning). |
| [Quest-On-Demand-Migration.md](Quest-On-Demand-Migration.md) | Quest ODM (SaaS; hybrid AD + coexistence tiers). |
| [AvePoint-Fly.md](AvePoint-Fly.md) | AvePoint Fly (SaaS; widest source list incl. Power Platform). |
| [BitTitan-MigrationWiz.md](BitTitan-MigrationWiz.md) | BitTitan MigrationWiz + Tenant Migration Bundle. |
| [Cloudiway.md](Cloudiway.md) | Cloudiway (SaaS; coexistence suite). |
| [CloudM-Migrate.md](CloudM-Migrate.md) | CloudM Migrate (hosted SaaS or self-hosted server farm). |
| [Saketa-Migrator.md](Saketa-Migrator.md) | Saketa Migrator (desktop; Teams/SharePoint/Slack focus). |
| [Apps4Pro-Migration-Manager.md](Apps4Pro-Migration-Manager.md) | Apps4.Pro (browser extension; broad workload list incl. Planner Premium, Power BI, Forms). |
| [Vendor-Questions.md](Vendor-Questions.md) | The question list to send every vendor before deciding. |
| [Pricing.md](Pricing.md) | Public list prices and packages per vendor, plus indicative cost formulas. |
| [comparison.html](comparison.html) | Interactive comparison page generated from these files. A customer-confidential variant ranked to one tenant's inventory is produced by `00-Assessment/New-ToolMatchReport.ps1` (output stays under `customers/`). |

`comparison.html` is **generated** by `tools/New-SaaSComparisonHtml.ps1` — do not
edit it by hand; regenerate it after editing any `*.md` data file in this
folder. GitHub renders it as source, so open the file locally in a browser.

## Partial-scope tools (not full tenant-to-tenant)

These tools appear in T2T searches but don't cover the full workload set — or
no longer exist. Listed so nobody wastes evaluation time.

| Tool | Covers | Why not full-scope / status |
|---|---|---|
| CodeTwo Office 365 Migration | Exchange mailboxes between tenants | Mailbox-focused; Teams/OneDrive/SharePoint/Planner coverage not part of the product's scope. <https://www.codetwo.com/office-365-migration/> |
| Kernel / SysTools-style mailbox tools | Mailboxes/PST | Mailbox-file-level tools; no Teams/SPO/identity project coverage. |
| Mover.io | Files into M365 | **Discontinued** — acquired by Microsoft 2019; service retired (ended Oct 31, 2024); functionality lives on as Microsoft **Migration Manager** (cloud sources → M365, files only — not T2T). <https://blogs.microsoft.com/blog/2019/10/21/microsoft-acquires-mover-to-simplify-and-speed-file-migration-to-microsoft-365/> |
| SkyKick | M365 migration suite for MSPs | **Acquired by ConnectWise (Sept 2024)** — availability/roadmap under ConnectWise; verify current offering. <https://www.geekwire.com/2024/seattle-cloud-migration-company-skykick-acquired-by-it-management-firm-connectwise/> |

## How to choose

Start with [Coverage-Ranking.md](Coverage-Ranking.md) for a scored overview: the widest tool is not automatically the most faithful, so weigh both axes against what the customer actually uses.

- **Match the workload split.** Chats, Planner, public folders, Power BI and
  Power Platform have very uneven coverage across tools — check the matrix
  cells for *your* mix, not just "Teams: Yes".
- **Hybrid AD source?** Quest documents on-prem AD migration + directory sync
  (add-ons); AvePoint Fly lists Active Directory as a workload but documents no
  directory-sync coexistence. ShareGate documents a cloud-accounts-only
  requirement (verify scope). With others you handle identity yourself.
- **Chat fidelity matters?** Compare the "Channel messages" and "1:1 chats"
  rows carefully: every tool has a different live-vs-HTML-archive split and
  member-mapping requirement.
- **Holds/compliance?** Native blocks held mailboxes/OneDrives entirely;
  third-party tools differ on Recoverable Items handling — and no tool
  migrates the hold itself.
- **Big tenant, tight timeline?** Ask about throttling/throughput (Vendor
  Questions), and check incremental/delta support per workload — native has
  none.
- **Coexistence during a phased move?** Cloudiway and Quest sell coexistence
  add-ons; the rest assume big-bang or manual forwarding.

## Choosing by size

See the **Scale** group in the matrix for the per-tool cells.

**Small (~200 users).** What matters: low operational overhead and simple
licensing. A flat annual subscription (ShareGate, Apps4.Pro) or small
per-user bundles (Cloudiway, BitTitan) all work; the desktop/multi-machine
distinction is minor — even 1–2 machines finish a 200-user scope quickly.
Single-machine constraints (ShareGate private chats) rarely hurt. Native is
a credible option if the scope is mailboxes+OneDrive+chats only and nobody
needs channel history, Planner, or delta passes.

**Mid-size (~6,000 users).** What matters: parallelism, project management,
coexistence duration, and cost model. Check: documented worker/concurrency
model (CloudM's hosted 155 threads / self-hosted secondaries; ShareGate's
activation count; Apps4.Pro's machine tiers; BitTitan's 20-user chat
concurrency), delta passes for long wave schedules, coexistence tooling for
the overlap period (Quest/Cloudiway), and how the license model behaves —
per-user/per-GB costs scale linearly while flat tiers do not. Chat-heavy
scopes deserve special attention: every tool caps live chat/post counts, and
at 6,000 users the archive-vs-live split becomes a real user-experience
decision. Directory-sync needs point at Quest (Cloudiway offers GAL/free-busy coexistence, not object sync); avoid any tool without
documented parallelism at this size without a pilot measurement.

## Combining tools

One project **can** combine tools — e.g. native orchestrator for
mailbox/OneDrive moves plus a third-party tool for Teams/chats and Planner.
Assign explicit ownership per workload up front (especially **Teams chats** —
only one tool should own chat migration to avoid duplicates and conflicting
chat threads at destination), and keep a single shared user-mapping table so
identities resolve identically in every tool.
