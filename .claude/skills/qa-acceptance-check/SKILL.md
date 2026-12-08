---
name: qa-acceptance-check
description: Verify a change against its Jira ticket the way the QA team's AI tester does - literally, statement by statement, across every entry point, role and state the ticket implies. Use before calling any ticket done, before asking to commit, before opening or updating a PR, and whenever the user asks to check work against the ticket ("check against the ticket", "проверь по тикету", "QA check", "всё сделано?", "is it done?"). This is spec coverage, not code review - run strict-self-review for the code itself.
---

# QA acceptance check

QA (poriya, an AI tester) reads the Jira ticket and tests every statement
literally on dev. Our work gets bounced for what we skipped, not for what we
built. Check the change the same way before anyone else does.

Finishing order: **qa-acceptance-check -> strict-self-review -> present to
the user.** Never say "done" while this table has a FAIL or an open QUESTION.

## 1. Load the whole ticket (stop if you can't)

Use Atlassian MCP (cloudId `mspprocess.atlassian.net`). Read:
- description and every AC field;
- ALL comments, oldest to newest - scope is often rewritten there
  (20155 AC1 changed on 23 Oct; 20156 EX1 replaced in a comment);
- attachments and screenshots - open the images;
- parent, subtasks, linked issues, epic - a subtask inherits the parent's
  wording (20836 bounced on the parent's "email/phone/name").

If the ticket cannot be read, STOP and tell the user. Never rebuild the
requirements from the diff or from memory.

## 2. Split into atomic, numbered requirements

- Every sentence and every bullet gives at least one item. Every noun in a
  list is its own item: "recipient (email/phone/name)" is three items.
  Missing one word is the most common bounce (20836 name, 20298
  "translucent", 20303 AC5 backend half).
- Expand "all / every / any / forms / users / views / paths" into concrete
  instances. Grep ALL apps (`mspprocess-ui/Web/*`: AlertManager.Web, Pod,
  ClientPortal, WhiteLabel, widgets) and ALL backend entry points
  (controllers, Public API, PSA hooks, Functions) for the feature. Second
  forms and other paths are the top shared miss (21114: EUV form AND
  Autotask/Freshservice VerificationTab; 20836: non-Pod send paths; 19728
  week and day view; 19902 opened from the sidebar).
- Quoted UI text: check character by character, including case,
  punctuation and every locale you touched (ui#2126 French copy).
- Design tickets: compare sizes, borders, disabled/hover/focus states with
  the design, not with MUI defaults (8 bounces: 20604-20630).
- Bugs: reproduce before the fix, re-verify after with the same steps.
- Add the implied items QA always tests, each as its own row:
  - reload and re-login keep the result (saved-state round trip; 19518,
    19621);
  - create / edit existing / delete / re-create, type or provider switch,
    clear a field (20156, 19988 leftover type; ui#2087 old subscription id);
  - validation, disabled and required states (20626 message on blur);
  - empty, loading and error states, unexpected API data (`{}` instead of
    `[]`, unknown enum, null; 16854, 16855, 16857);
  - every role that can reach it; tenant and customer isolation (19621);
  - list sort, filter, paging if a list is involved;
  - siblings next to the change: other screens with the same component,
    long text, other variants (20341, 20016).
- Anything ambiguous or conflicting (AC vs Engineering Notes, 20298)
  becomes a QUESTION for the user. Never guess silently.
- After a QA return, every probe in the QA comment is an item: replay the
  exact request (same ids, same forged values, e.g. 20836 S3 forged
  `contactName`, F5 unknown contact id) and expect the result QA asked for.
  QA "side findings" are items too: fix them or move them to a named
  follow-up ticket; never leave them unmentioned.

## 3. Trace every item to code

For each item write the `file:line` that implements it (frontend and
backend are separate repos - run git/grep in each). No location means
`NOT IMPLEMENTED`, which is a FAIL.

## 4. Get evidence - never PASS without running it

Per item, one of:
- **Live**: playwright MCP against http://localhost:3000 (the user's dev
  server on the dev API). Keep a screenshot and the network payload that
  proves it (request body for "sends X", response for "returns Y").
- **Test**: a named test that exercises the exact path and passed in this
  session (`dotnet test --filter`, `vitest run <file>`). A test that skips
  the path (no recipient, calls the action directly) does not count.
- **Otherwise**: UNVERIFIED. Say what is needed to verify it.

Env and deploy problems (CORS, not deployed, PR still open) are reported as
such, not as PASS.

## 5. Output

| # | Requirement (quoted) | Implemented at | Evidence | Status |
|---|---|---|---|---|
| 1 | "..." | `path:line` | screenshot / test name / payload | PASS / FAIL / UNVERIFIED / QUESTION |

Then:
- **Gate:** list every FAIL and QUESTION. The task is not done until they
  are fixed or answered by the user. Scope moved to a follow-up ticket is
  listed as "moved to KEY", never as PASS.
- **How to test** (English, for the PR description): numbered steps QA can
  repeat on dev, one per requirement group, with the expected result.

Then run **strict-self-review** on the same change.
