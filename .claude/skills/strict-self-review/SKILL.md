---
name: strict-self-review
description: Review your own diff the way the Devin PR reviewer does, before asking to commit or push and before saying a task is done. Traces every changed contract to all callers and every changed field to all writers and readers across both repos, runs an independent reviewer subagent, fixes confirmed findings and repeats. Use on "review your diff", "self-review", "проверь свой код", "перед коммитом", "ready to commit?", and automatically before any commit, push or PR. Run qa-acceptance-check first for spec coverage.
---

# Strict self-review

Devin keeps finding real bugs in our PRs after push: 66 inline findings in
80 PRs, 7 of them security on one PR (MSPProcess#8009). Nearly all come
from one cause: a contract or a data source changed and not every caller,
writer or sibling was traced. Find them before Devin does.

Finishing order: **qa-acceptance-check -> strict-self-review -> present to
the user.** Do not ask to commit while a BLOCKING finding is open.

## 1. Scope

Collect the full diff of every repo you touched. They are separate git
repos - run git in each:
- `MSPProcess/` (backend), `mspprocess-ui/` (frontend), workspace root
  (devcontainer).
- Include untracked files. Exclude the `settings.Local.json` typechange.

## 2. Mandatory tracing (do it, write down what you found)

1. **Contracts.** For every changed endpoint, DTO/model field, validation,
   error code, hook, thunk or shared function: grep ALL callers in ALL
   frontend apps (`mspprocess-ui/Web/*`) and ALL backend projects
   (controllers, Public API, Functions, PSA hooks, services). List each
   caller and say whether it still works.
   Misses: ui#2175 second EUV form (VerificationTab) never sent the new
   field; MSPProcess#8009 guard accepted RecipientContactId but
   `SendCodeAsync` still required ContactId.
2. **Data semantics.** For every entity, column or cache key whose meaning
   or source changed: find all writers and all readers. Check that a value
   you now rely on is not overwritten elsewhere and that readers still mean
   the same thing. Misses: #8009 `VerificationDateTime` overwritten on
   confirm; email sends counted against SMS because the record stores both;
   the verification record named the wrong contact; ui#2096 stale names.
3. **Lifecycle.** Walk create -> edit -> delete -> re-create, re-invite,
   provider/type switch, field clear. Every flag or id must be reset.
   Misses: 20825 re-invite kept IsRegistered/RoleId; ui#2087 old
   subscription id; ui#2018 cleared template kept values.
4. **FE <-> BE contract.** Names, casing, nullability, enums, `''` vs
   `null` vs missing, error shape (`errorCode`), headers through CORS
   (ui#2062, ui#2092).
5. **Siblings.** Same component or rule elsewhere: other forms, read vs
   edit paths, other PSAs (MSPProcess#7991 read fixed, edit not).
6. **Persistence limits.** When the source of a stored value changes
   (request -> PSA, sync, another table), compare the new source's max
   length and nullability with every column, template and note it lands
   in (#8011: synced names up to 250 chars into a 100-char column failed
   the insert and blocked delivery).
7. **Mapper parity.** When you call a repository method, read its real
   implementation for every PSA, not the interface: two methods on the
   same endpoint can map differently (#8011: Autotask `GetContactAsync`
   truncates items, `GetContactCommunicationItemsAsync` does not; CW and AT
   mappers dropped the company id). Mock repositories the way the real ones
   behave - a mock that returns `NotFound` where the real code returns a
   plain error hides the bug (#8011).

## 3. Checklist (from Devin and QA evidence, ranked by frequency)

- Null, empty, whitespace, malformed, overlong input on every new field
  (7: ui#2096 null crash, ui#2175 blank id, #7991 overflow ids).
- Async race and stale state: multi-tab, stale closure, missing effect
  deps, request-id guards for responses that arrive late (7: ui#2124/2125,
  ui#2081).
- Error paths: no swallowed catch, no failure rendered as an empty list,
  outage not reported as a user error (7: ui#2081, ui#2044, #8009).
- Security on identity and matching: exact matching, not suffix or
  case-folded shortcuts; authz and tenant scope from the principal, never
  from the body; rate limits atomic (4 on #8009).
- Values taken from the request body that the server can resolve itself
  (20836 QA: contact name, company). When you switch such a value to a
  server source, check which providers actually fill it (#8011: CW and AT
  left `CompanyId` empty, Syncro put the mobile number in `CompanyName`).
- Changing a shared repository or mapper changes every other caller: list
  them and state the behavior change (#8011: filling `CompanyId` opened
  contact access for company-restricted technicians).
- External API assumptions: headers, paging, shapes verified against docs
  or a real response (4).
- Refactor dropped existing behavior: validation, touched state, required
  checks (ui#2096).
- Tests really exercise the claimed path (#8009 ServiceNow test sent no
  recipient; #7991 test bypassed routing).
- Generated indexes and docs updated (`knowledge/code-index` per
  MSPProcess CLAUDE.md).
- Repo rules: no tests nobody asked for, no code comments, shared
  components over raw MUI, no inline styles, no unrelated formatting or CI
  changes in the diff (15 Devin findings). No package upgrades, no
  compiler-warning cleanup, no AI attribution.
- Leftover debug code, dead code, TODOs.

## 4. Independent reviewer

Spawn a fresh subagent following the read-only pattern of
`MSPProcess/.claude/agents/code-reviewer.md` (read-only, findings anchored
to diff lines, BLOCKING/ADVISORY). Give it ONLY: the ticket key and full
text (with QA comments), the repo paths and the diff commands. Never give
it your conclusions or this file's examples as "already checked".

**Use the full brief every time, never narrow questions.** On #8011 three
passes with hand-picked questions each found new defects and still missed
what Devin found, because nobody asked about column limits or what each
PSA really returns. Run the review with the `pr-review` skill (one
reviewer over the blast radius + one validator); do not hand-write
reviewer prompts. Its finders must also cover, in this order:
1. sections 2.1-2.7 tracing, each with a log;
2. a **provider matrix** whenever code consumes an integration interface:
   one row per implementation (AT, CW, Halo, Freshservice, Kaseya,
   SuperOps, Syncro, ServiceNow, ...) with what the method really returns
   for success, not found, outage/throttle and missing fields, read from
   the implementation, not the interface;
3. a **destination table** whenever a value's source changes: every column,
   template, note, log and API response it reaches, with max length,
   nullability and encoding (HTML email bodies);
4. the section 3 checklist;
5. tests that mock a dependency differently from its real behavior.

**Fix the whole class.** When Devin or the reviewer names some providers
or callers, fix and test all of them (#8011 company fixed for CW/AT only
came back on #8015 for Syncro, SuperOps and the AT name).

**After fixing, re-trace, don't patch.** A fix is a new diff: rerun the
section 2 tracing for every file the fix touched before the next reviewer
pass. On #8011 each point fix (company pair, 404 handling, mapper switch)
created the next finding.

For every finding: reproduce or read the code and mark **confirmed** or
**false positive** (with the reason). Fix confirmed ones, re-run the
affected tests, then run a new reviewer with the same full brief on the
new diff. Repeat until no BLOCKING finding is left. A remaining gap the
user agrees to defer goes into a named follow-up ticket, never silence.

## 5. Output

| Finding | `file:line` | Severity | Verdict | Fix applied / reason rejected |
|---|---|---|---|---|

Plus the tracing log from section 2 (each changed contract -> callers
checked), the provider matrix and the destination table when they apply,
and any behavior change for other callers (state it in the PR). Only then
ask the user for permission to commit or push.
