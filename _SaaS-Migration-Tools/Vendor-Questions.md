# Questions to send every vendor

Checked: 2026-12-04

Send this list to each candidate vendor's pre-sales engineering. Answers
override anything in the public docs — get them in writing.

## Identity / source environment

1. Our source users are synced from on-premises AD (hybrid). Do you support
   migrating them, and what happens to `on-premises` attributes / the sync
   anchor in the target? Any requirement that accounts be cloud-only?
2. How do you handle guests — migrated, re-invited, or dropped? Do external
   shares in SharePoint/OneDrive survive?
3. What happens to a user who has no mapping entry? Which content is skipped
   vs. migrated unmapped?
4. Distribution lists, mail-enabled security groups, dynamic DLs — coverage?

## Exchange

5. How are mailboxes under litigation hold / retention policies / eDiscovery
   holds handled — blocked, skipped, or migrated (and which folders:
   Recoverable Items incl. Purges/DiscoveryHolds/Versions)? Do we need to
   restore inactive mailboxes first?
6. In-place and auto-expanding archives: supported? Any aux-archive limit?
   Do archives migrate in the same pass?
7. Folder-level and mailbox-level permissions (Full Access, Send As, Send on
   Behalf), mailbox rules, categories — what survives?
8. Do you provide mail coexistence (forwarding, shared domain, free/busy,
   GAL sync) during a phased migration, or is that our problem?

## Teams

9. Channel history fidelity: which posts land as live native posts (import
   API with original author/timestamp?) vs. HTML archive? What are the caps
   per channel/team, and can they be raised?
10. Reactions, inline images, code blocks, GIFs, mentions, edited/deleted
    messages — which survive?
11. Private and shared channels: supported? Any post-import-mode workaround?
12. 1:1/group/meeting chats: how far back does history go? Do 1:1 chats
    become group chats? What happens when a chat member is unmapped or has
    left? Are meeting chats still tagged as meeting chats?
13. Tabs, apps, Planner plans, OneNote, Wiki, Lists tabs — itemized list of
    what migrates vs. what must be recreated.

## OneDrive / SharePoint

14. Holds on OneDrive accounts: blocked, or migrated?
15. Version history: full or last-N? Author/timestamps preserved?
16. Unique permissions, sharing links, external shares?
17. Sensitivity labels and retention labels on content — carried, reapplied,
    or dropped?
18. Pre-provisioned target sites/OneDrives — conflict handling?

## Operations

19. Incremental/delta passes: per workload, what is picked up (new items,
    edits, deletions, permission changes)? Any deadline (e.g. change-log
    retention)?
20. Throughput and throttling: expected GB/day for our size, how you handle
    Microsoft throttling, parallelism/concurrency limits.
21. Data residency: where is the migration service hosted, where is data
    staged/cached, GCC/GCC High support if relevant?
22. Error handling and retry: per-item retry, report formats, can we get a
    complete per-object audit trail for compliance sign-off?
23. Required permissions/admin consent: exact Graph/app permissions and
    admin roles needed on source and target; MFA constraints on migration
    accounts.
24. Rollback/undo story: what can be reverted after cutover?

## Scale / throughput (evaluate for ~200 and ~6,000 users)

28. Throughput per day for each workload — mail GB/day, OneDrive GB/day,
    SharePoint GB/day, Teams channels/day, chats/day — at our sizes.
29. How many parallel workers/machines/agents can we run? Which parts are
    single-threaded or single-machine (e.g. chats)?
30. How do you handle Microsoft throttling — automatic backoff, per-user
    concurrency caps, best practice settings?
31. How many concurrent migration waves/batches can the project run? Any
    per-batch or per-project object limits?
32. What does monitoring/audit look like across thousands of items —
    dashboards, per-object logs, exportable audit trail, error retry at
    scale?
33. Pricing at 200 users vs. 6,000 users — is the model per user, per GB,
    flat, or machine-based, and what does it cost at each size? What
    consumes/reconsumes a license (renames, re-runs, failed items)?
34. At 6,000 users over multiple months: what coexistence features run for
    the whole overlap (mail routing, free/busy, directory sync) and what do
    they cost?
35. Which mailbox items (archives, group mailboxes, anything else) still use
    EWS, and how will they migrate after Microsoft shuts EWS down on
    2027-04-01? Do Kiosk/F1/F3 mailboxes need a license change first?

## Commercial

36. Exact licensing model for our scope: N users, N mailboxes, N TB
    OneDrive/SharePoint, N Teams — what consumes a license, when is it
    consumed, can it be reused? Trial limits?
37. What's included in support during the migration window (hours, SLAs,
    named engineer for cutover)?
38. Price for our stated scope — written quote.
