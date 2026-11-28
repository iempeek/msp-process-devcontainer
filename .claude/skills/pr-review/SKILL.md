---
name: pr-review
description: Deep review of our own PR / diff that finds the bugs Devin finds - regressions for other providers and readers, partial failures, races, lifecycle leftovers, old data, duplicate calls - plus code quality. Scoped to the blast radius of the diff (changed code, its callers, readers of changed data, sibling implementations), not the whole repo. One reviewer agent by default, one validator pass. Use for "review", "ревью", "проверь PR", "review like Devin", inside strict-self-review, and before any push.
---

# PR review

Goal: find every defect in OUR change that the author would fix, each with
a concrete failing trace, before Devin or QA does - at a sane cost. Read
only: never edit, commit or post.

Method comes from the public reviewer prompts (Anthropic `/code-review`,
`/security-review`, Codex review rubric: find with lenses, then validate
each finding, keep only demonstrable ones) and from 207 Devin findings on
our backend (`evals/devin-findings.tsv`), which tell where bugs are.

## Cost rules

- Default: **1 reviewer agent** (sections 1-3) + **1 validator agent** for
  all its candidates together (section 4). Do it inline if the diff is
  under ~150 lines.
- Split into 2-3 reviewers only for a diff over ~800 lines or 3+ unrelated
  areas - split by area, not by lens.
- Search with `git grep` (indexed, skips `node_modules`, `bin`, `obj`),
  never `grep -r` over a repo root: one `grep -r` in `mspprocess-ui` ran 27
  minutes. Scope searches to paths: `git grep -n X -- 'Core/*.cs'`.
- Never review generated files (`knowledge/code-index`, `graphify-out`,
  migrations designer) beyond "was it regenerated".

## 0. Blast radius (first, written down)

From `git diff <merge-base>...HEAD` in each touched repo, list:
1. **Behavior changes**, one line each ("value V now comes from S instead
   of the body", "M returns NotFound instead of Error when C", "mapper P
   now fills F", "new remote call on path X").
2. **Radius**: for each changed method/field/contract - its callers
   (`git grep` the name, both repos), the readers of any changed data
   (filters, search, reports, templates, columns, caches), and the sibling
   implementations of any interface method it calls or changes (every
   PSA). This list IS the review scope; nothing outside it is read.

## 1. Lenses (one reviewer walks all five over the radius)

**L1 Delta per provider and reader** (Devin: missing company on
records, "allowed contacts 403 across five integrations").
Before/after table per behavior: rows = every provider implementation (read
the real method body), data present/absent/null/"0"/overlong, every
caller. A row where after is worse is a candidate. When a value's source
moves (request -> server), the new source must be as complete as the old
one for every provider, and every reader of that value (permission and
company filters, settings lookups keyed by it, search, emails) must still
work when it is null.

When a change makes a path reachable that was not before (an access check
now passes, a fallback now returns data), read every field that path
returns: it was never exercised (#8017: Autotask contacts opened for
restricted technicians had no `ContactId`). A value's destinations include
what is SENT (SMS, email, push, notes), not only columns: cut or encode it
once at the source, not per sink (#8017: name cut for the DB, full 250
chars in the SMS).

**L2 Partial failure and concurrency** (Devin's largest red group).
For each multi-step operation: failure/timeout/cancel after EACH step -
what state is left, is it reported as success, was a working value
overwritten first? Two requests at once: read-modify-write, check-then-act.
On a dependency outage: fail-open or fail-closed, error shown as "not
found" or as an empty list?

**L3 Lifecycle and existing data.**
Create/update/delete/re-create, re-invite, provider switch, tenant purge:
everything created is cleaned up. Rows, cache entries, links and settings
that exist before this deploy; migrations up and down; every
`settings.{Environment}.json` layer.

**L4 Contracts and boundaries.**
Every caller of a changed signature/DTO/error code still works. Paging and
limits on remote lists; time windows, time zones, DST; ID formats; enum
parsing; tenant scope from the principal; exact identity matching; atomic
limits; HTML/encoding where a value lands in a body.

**L5 Cost, tests, code quality.**
- Remote calls per path per provider: the same read twice (one mapper
  returns less than another for the same endpoint), calls in loops,
  undisposed responses.
- Tests reach the claimed path; mocks behave like the real implementation
  (status codes, null vs error, truncated lists).
- Refactor parity: when code moves into a shared helper, every input the
  old code tolerated (null lists, missing fields, short-circuited `??`
  that never read a list) must still be tolerated - diff old vs new per
  caller (#8017: shared Kaseya builder enumerated lists the old
  `custom ?? list.First()` never touched, null lists blocked sends).
- Quality: duplicated logic that should be one helper, mappers for the
  same endpoint that disagree, dead code, misleading names, needless
  allocations, comments (repo rule: none), StyleCop/CLAUDE.md rules with
  the exact rule quoted.

## 2. What counts

Report only if all hold (Codex rubric): real impact on correctness,
security, data, cost or maintainability; discrete and actionable;
introduced or made reachable by this change; the affected code is
identified, not speculated; not an intentional change per the ticket; the
author would fix it. Pre-existing issues go in a separate short list.
Prefer no finding over a weak one; never drop a real one because it is
out of the ticket - name a follow-up.

## 3. Candidate format

```
[P0-P3] Title: the behavior ("Verification history loses company data")
file:line (head sha), range <= 10 lines
Scenario: inputs/providers/states.
Example: concrete input -> concrete wrong result.
Evidence: file:line for every hop.
Fix: covering EVERY member of the class (all providers, all callers) + test.
Confidence: 0.x
```

P0 data loss/security/broken for all; P1 wrong result for a real input;
P2 degraded for some providers/states; P3 cost, tests, quality.

## 4. Validate (one agent, all candidates)

A fresh agent gets the diff command, head sha, ticket intent and the
candidate list - not the reviewer's reasoning. For each it tries to
DISPROVE: re-derive the trace hop by hop, look for code that already
handles it, check it is introduced by this change. Verdict CONFIRMED /
FALSE POSITIVE (reason) / OVERSTATED (new priority), confidence. Keep
confirmed and overstated with confidence >= 0.7.

## 5. Output

Confirmed findings by priority; then pre-existing issues; then the blast
radius and before/after tables; then rejected candidates with reasons;
then "patch is correct / incorrect" in one or two sentences.

## 6. Checking the skill itself (rare, on request)

`evals/devin-findings.tsv` lists Devin findings with the commit he
reviewed. To check a change to this skill, run it on ONE or two of those
commits (`git worktree add --detach /tmp/eval/<pr> <commit>`, diff from
the merge-base) without showing the reviewer the file, and compare. On
PR 8015 the five-lens pass found both Devin findings plus two he missed
(company-keyed verification settings, failed contact read leaves a blank
name).
