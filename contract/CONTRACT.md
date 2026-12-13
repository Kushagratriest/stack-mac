# Stack shared contract, v2

Status: draft. Reference implementation: `stack_core.py` (behaviour there wins over this text; tests in `test_stack_core.py`).

## 1. Purpose

People (Kush, Naman, Aayush, Chhavi) and agents (Claude, Antigravity) hand work to each other through **plain files**. The Mac app (Swift), a future Windows app (Python) and agents (through MCP) read and write the same files, so the format is the product. v2 only **adds** to v1: every v1 file still parses and works.

Non-goals: no database, no server, no real security boundary. Scoping (section 7) is an application-level rule on a folder everyone with filesystem access can read. Never put passwords, keys or bank details in any file.

## 2. Layout

```
<root>/                                  default root is configurable; sync transport (git, cloud folder) is out of scope
  people/<person-slug>/
    inbox/      <YYYY-MM-DD>-<slug>-<id>.md     sent to this person, not yet accepted
    tasks/      ...                              accepted task (also question, study, note)
    plans/      ...                              accepted plan
    research/   ...                              accepted research
    archive/    ...                              done with, or expired
  channels/<channel-slug>/
    channel.md                                   members, title, pinned deadline/links
    messages/<YYYYMMDD-HHMMSS>-<id>.md           one message per file
```

- `<person-slug>` is the owner's person (agent `Claude (for Kush)` -> `kush`; external agent Antigravity -> `antigravity`). Slugs are `[a-z0-9-]`, max 40; Windows reserved names (`con`, `nul`, `com1`...) get a `-x` suffix.
- `<id>` is 8 lowercase hex characters, unique across the whole root. `<slug>` is the title slugified (max 40).
- File names never contain `: " < > | ? * \ /`, and never end in `.` or space (Windows-safe). Files are UTF-8, LF line endings (CRLF is accepted when reading).
- Kind -> folder on accept: `task`->`tasks`, `plan`->`plans`, `research`->`research`; `question`, `study`, `note` -> `tasks`.
- Anything newly sent lands in the **recipient's `inbox/`** until they, or an agent acting for them, accept it.
- Writers write to `.<name>.<random>.tmp` in the same folder, fsync, then rename (`os.replace`). Readers only look at `*.md`; leftover `.tmp` files are ignored and may be deleted.
- Sync conflicts: an item is edited in place (last writer wins; the Thread makes lost updates visible). Channel messages are one file each, so they never conflict.

## 3. File format

```markdown
---
v: 2
id: 7f3a9c1e
from: Claude (for Kush)
to: Naman
kind: research
title: OTP lock screen options
status: doing
priority: high
due: 2026-12-12T18:00
created: 2026-12-08T10:00
updated: 2026-12-08T10:05
owner: Naman
audience: [Chhavi]
expires: 2026-12-20
tags: [offpay, otp]
links: [https://example.com/spec, docs/otp.md]
parent: 4f7aeaf5
claim_by: Claude (for Naman)
claim_at: 2026-12-08T10:05:00
claim_until: 2026-12-08T11:05:00
files: [docs/otp.md]
---

## What
Compare three OTP lock-screen designs.

## Why
We must pick one before the demo.

## Done when
- [ ] table of options
- [ ] recommendation

## Thread
- 2026-12-08 10:00 · Claude (for Kush): sent
- 2026-12-08 10:05 · Claude (for Naman): [doing] claimed until 11:05
```

Parsing rules (same as v1): front-matter is `key: value` lines between `---` fences; a trailing ` # comment` on an unquoted value is dropped; `[a, b]` is a list. **v2 additions:** a value may be a JSON string in double quotes (`title: "Fix #12"`); list items may be quoted too (`["a, b", x]`). Writers quote when a value contains ` #`, starts with `"` or `[`, or (in lists) contains `, [ ] " #`. Values are single-line. Unknown keys and unknown `## Sections` must be preserved when rewriting. Sections are `## What`, `## Why`, `## Done when`, `## Thread` (Thread last). Thread entries are `- YYYY-MM-DD HH:MM · by: [status] note`; continuation lines of an entry are indented two spaces.

### Front-matter keys

| key | type | since | meaning |
|---|---|---|---|
| `v` | int | v2 | contract version; **absent = v1**; writers always write `2` |
| `id` | 8 hex | v1 | unique id |
| `from` | name | v1 | sender; agents write `Claude (for Kush)` |
| `to` | name | v1 | recipient |
| `kind` | enum | v1 (`research` v2) | `task plan research question study note` |
| `title` | string | v1 | max 120 chars |
| `status` | enum | v1 (`archived` v2) | section 4 |
| `priority` | enum | v1 | `low normal high` |
| `due` | ISO | v1 | optional |
| `created` | ISO minute | v1 | `YYYY-MM-DDTHH:MM`, local time |
| `project` | string | v1 | optional |
| `files` | list | v1 | paths relative to the project repo |
| `mode`, `model`, `conv`, `run` | string | v1 | agent hand-off details (mode `plan accept-edits auto`) |
| `owner` | name | v2 | person whose folder holds the item; default = person of `to` |
| `audience` | list | v2 | extra readers (section 7) |
| `expires` | ISO | v2 | after this the item is archived (section 8); date-only = end of that day |
| `claim_by`, `claim_at`, `claim_until` | name, ISO seconds | v2 | the `claim {by, at, until}` object, flattened (section 5) |
| `updated` | ISO minute | v2 | last write |
| `tags` | list | v2 | free labels |
| `links` | list | v2 | URLs or file paths |
| `parent` | id | v2 | parent item (subtask, plan -> tasks, hand-off) |

Times are local naive ISO-8601; a timezone offset is accepted when reading and converted to local.

## 4. Statuses and kinds

Statuses (v1 unchanged): `proposed` (agent hand-off waiting for a human), `new`, `seen`, `doing`, `question`, `done`, `declined`. v2 adds `archived` (item lives in `archive/`).
Typical flow: `new -> seen -> doing -> question <-> doing -> done`. Setting `archived` moves the file to `archive/`; setting any other status on an archived item moves it back to its kind folder. `done`, `declined`, `archived` clear a claim.

## 5. Accepting and claiming

**Accept.** Only the recipient's person, or an agent acting for them, may accept (moves `inbox/` -> kind folder). Exception: a `proposed` hand-off to an external agent (Antigravity) may only be accepted by the **human** it was proposed for (the sender's person); agents never approve their own hand-offs. Accept turns `proposed` into `new`.

**Claim.** Before working on an accepted item, an agent or person claims it for `minutes` (default 60, max 7 days): `claim_by/at/until` are written and a `new/seen` item becomes `doing`. Rules:
- A claim whose `until` has passed does not exist (readers treat it as absent; the next write drops it).
- While a live claim exists, another claimant gets `ClaimConflict` unless `force=true` (the Thread records "took over from X").
- "Same claimant" means the same name, or a person and an agent acting for that person (`Naman` and `Claude (for Naman)` may renew each other's claim; `Claude (for Kush)` may not).
- While claimed by someone else, you may only add a note, not change status or fields.
- `release` clears the claim (`doing` -> `seen`); only the claimant (or `force`) may.
- Claiming an item that is still in `inbox/`, `archive/` or `proposed` is refused: accept first.

## 6. Hand-off chains

`handoff(from_item, to, note)` creates a **new** item with `parent = from_item`, `to = to`, files/project/priority copied, and writes "handed off to X as <id>" into the parent's Thread. The child's readers include everyone who could read the parent; the parent is not shown to people only on the child. Hand-off to an external agent (Antigravity) starts as `proposed` (section 5). Example "research X then hand to @antigravity": item A (`kind: research`, to Claude) -> Claude finishes A -> `handoff(A, "Antigravity", "implement option B")` -> child B (`parent: A`). `@claude` in `to` means `Claude (for <sender's person>)`. The chain is the `parent` links; there is no children field.

## 7. Scoping

A reader is a name: a person (`Kush`) or an agent (`Claude (for Kush)`, `Antigravity`). Its identities are the full name, the bare agent name (`Claude`) and the person it acts for (`Kush`).

- An item is visible to a reader if any identity matches **from, to, owner or any `audience` entry** (each entry also grants its person: `Claude (for Kush)` grants `Kush`). So `audience` only **adds** readers; sender, recipient and owner can never be locked out. A bare `Claude` in `audience` admits every Claude instance; use `Claude (for Chhavi)` to be specific.
- Invisible items behave as if they do not exist (`NotFound`, never "forbidden") in get, list, inbox, update, claim, accept, handoff.
- A channel is visible only to its members; non-members and missing channels give the same `AccessDenied`. A member entry grants the same identities as above (so an agent acting for a member can read).
- `inbox(reader)`: unaccepted items whose owner is the reader's person, plus `proposed` hand-offs the reader's person still has to approve. Expired items are not listed.
- `audience` and `owner` may be changed only by the owner or sender.
- This is an application rule, not encryption. Trusted apps enforce it; do not store secrets.

## 8. Expiry and archive

When `expires` has passed, readers treat the item as gone (not listed) and housekeeping `archive_expired(now)` moves it to `archive/`, sets `status: archived`, adds a Thread line by `system`, and returns the count. The Mac/Windows app should run it on launch and periodically. Nothing is ever deleted by the contract.

## 9. Channels and messages

`channels/<slug>/channel.md` (slug `[a-z0-9-]`, max 40):

```markdown
---
v: 2
slug: offpay
title: OffPay team
created: 2026-12-08T10:00
created_by: Kush
members: [Kush, Naman, Claude (for Kush)]
pinned_deadline: 2026-12-20T09:00
pinned_links: [https://example.com/doc]
---
```

`channels/<slug>/messages/20261208-100030-9c1d2e3f.md` (name = local time of `created` + id; sorting file names sorts messages; a poster whose clock is not later than the newest file gets newest+1s so local order stays strict):

```markdown
---
v: 2
id: 9c1d2e3f
channel: offpay
from: Claude (for Kush)
created: 2026-12-08T10:00:30
mentions: [Naman]
reply_to: 5a6b7c8d
---

@naman the research is ready, see 7f3a9c1e.
```

`mentions` are parsed from `@name` (not preceded by a word character, `.` or `@`; matches a member's full name or bare agent name, case-insensitive) plus explicitly passed names. Messages are immutable; to correct one, post a new one.

## 10. MCP tools

Apps and agents expose exactly these tools. The acting identity comes from the server (`STACK_AS`, e.g. `Claude (for Kush)`), not from a parameter; "reader" below is that identity. Errors: `not_found` (also for hidden), `access_denied`, `claim_conflict`, `invalid`.

| tool | params | returns |
|---|---|---|
| `stack_send` | `to, kind, title, what, why?, done_when?[], due?, priority?, audience?[], expires?, tags?[], links?[], parent?, project?, files?[]` | item |
| `stack_inbox` | none | items awaiting accept |
| `stack_list` | `kind?, status?, owner?, include_archived?` | items (visible) |
| `stack_get` | `id` | item |
| `stack_accept` | `id` | item (moved) |
| `stack_claim` | `id, minutes?=60, force?=false` | item |
| `stack_release` | `id, force?=false` | item |
| `stack_update` | `id, status?, note?, title?, priority?, due?, project?, tags?[], links?[], audience?[], expires?, files?[], owner?, parent?` | item |
| `stack_channel_post` | `channel, text, mentions?[], reply_to?` | message |
| `stack_channel_read` | `channel, since?` | messages, oldest first |
| `stack_handoff` | `from_item, to, note, kind?=task, title?` | new item |

**Rule: agents never read loose `.md` files outside the layout; they use these tools.** An agent must not browse `<root>`, open v1 folders or other people's folders directly; the tools are where scoping, claims and atomic writes happen. When an agent starts a session it calls `stack_inbox` and leads with what it finds (v1 rule kept: explain, propose, ask before doing).

## 11. Migrating v1

v1 is a flat folder of `<date>-<slug>-<id>.md`. `migrate_v1(src, root)` **copies** each file into the layout (originals are never modified or deleted; re-running skips ids already present), adds `v: 2` and `owner` (person of `to`), and places it in `inbox/` if its status is `proposed` or `new`, otherwise in its kind folder. Files without an 8-hex `id` or with an unknown kind are skipped and reported. Old v1 readers ignore the new keys; do not point a v1 app at the v2 layout.

## 12. Known limits

- No locking: two simultaneous edits of one item race (last writer wins).
- Scoping is honest-app enforcement only.
- Minute-resolution timestamps on items; claims and messages use seconds.
- `Done when` checkboxes are plain text; apps toggle `[ ]`/`[x]` themselves.
