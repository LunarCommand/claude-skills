---
name: qa-plan
description: >-
  Always use this skill when the user wants to know what to test, check or
  verify before deploying, releasing or merging a change that is already built.
  Triggers include "what should I test before I ship this", "QA plan for PR
  123", "make a test plan for this release", "pre-deploy checklist", "release
  checklist for v1.4.0", "what do I need to check before deploying", "how do I
  verify this works", "QA this branch", "what could this change break", and
  "give me a checklist to sign off on". It reads a diff, a PR or a release
  range, with any feature plan as context, confirms scope in a few questions,
  looks at the change once for each kind of check, asks about anything it
  cannot work out, and writes a QA plan to /_qa/ in which each check says what
  to do, whether an agent or a human can run it, and what counts as evidence
  that it passed. Not for finding defects in code (adversarial-review),
  planning a feature before it exists (feature-planning), or proving a test
  fails when broken (mutation-test).
---

# QA plan skill

Writes the checklist someone works through before deploying a change, so the
deployment rests on evidence that it works rather than on confidence. It covers
the whole verification surface — running a script, calling an API, querying the
database, clicking through a flow, reading a log — not only automated tests.

Every check says what to do, who can do it, and what counts as evidence that it
passed, and carries a result line that starts as `not run`. A plan with only the
first two is a to-do list. The evidence and the recorded result are what make a
worked-through plan the justification for a deployment.

The reader may be a second person verifying the work or the author checking their
own. Nothing can enforce the separation, so write every check for someone who did
not build the change, and never assume a second person exists.

It runs in the current session, with no subagents, because it has to stop and ask
the user things as it goes, and a subagent cannot.

## Where this sits

Four skills touch verification. Each answers a different question at a different
moment:

| Skill | When | What it gives you |
| --- | --- | --- |
| `feature-planning` | before the code exists | the automated tests a feature should have, predicted from its requirements |
| `adversarial-review` | before merging | defects in the code, found by trying to break it |
| `mutation-test` | once a test exists | proof that the test fails when what it covers breaks |
| `qa-plan` | before deploying | the checks, manual ones included, that give evidence the built change works |

## What it never does

- **It never runs a check, a test, or any command that changes state.** It reads
  the change and plans. The person working through the plan, or an agent working
  for them, runs the checks.
- **It never marks a check passed.** A result is written only by whoever ran the
  check, and only with its evidence beside it.
- **It never edits a feature plan.** It reads `/_plans/` and writes nothing but
  its own file. A gap it finds against a feature plan is recorded in the QA plan
  with the section it belongs to; amending the plan stays the user's decision.
- **It never replaces `mutation-test`.** It can say a check rests on a test nobody
  has proven; proving that test bites is the other skill's job.

## Input

- **The target** — a PR number, a branch, a range (`A..B`), or a release
  (`v1.3.1..v1.4.0`, or "everything since the last tag"). **It must be
  committed.** The plan records the two commits it was built from, so every check
  describes one fixed state of the code, and uncommitted work has no commit to
  record. If the user points at uncommitted work, say so and offer to wait while
  they commit it.
- **A feature plan**, optional. Use the one the user names. Otherwise look in
  `/_plans/` for a plan whose name matches the branch or PR; use it only if exactly
  one does, and say which in the scope questions. With none, the QA plan simply has
  no predicted-versus-actual comparison and says so.
- **Axis overrides**, optional. The matrix's axes are fixed by default so that two
  QA plans can be compared; the user can name different surfaces or environments.

## Step 1 — Resolve the target and read the context

1. **Pin the refs.** Resolve the target to a base and a head commit. For a PR,
   `gh pr view <n> --json baseRefName,headRefName,headRefOid` and the merge base of
   the two; for a release, the two tags; for "since the last tag", the highest
   `v<number>` tag and `HEAD`. Record both shas. From here on, read every file at
   the head with `git show <head>:<path>`: the working tree may be on another
   branch, and a file read from it describes different code.
2. **Measure the change.** `git diff --stat <base> <head>` and the changed paths.
   Read the full diff when it is small enough to hold in one sitting. For a large
   one, keep the stat and the paths, and open files at the head as each lens needs
   them.
3. **Read the feature plan, if there is one, by heading:** `## Success Criteria`,
   `## Test Definitions` and `## Coverage`. A heading that is missing or renamed is
   reported, never guessed at — say which one, and carry on without it.
4. **Settle the acceptance criteria.** With a plan, they are its success criteria,
   marked **stated** and citing their `SC-<n>`. Without one, derive candidates from
   the diff and the CHANGELOG entry and mark every one **derived**: a criterion the
   skill invented must never read like one the user set.
5. **Find the environments.** Look for what the repository says: deploy workflows,
   the README and `docs/`, the keys in `.agent.env`. Cite where each came from.
   Anything the repo does not state is an open question for Step 3, never a guessed
   `staging`.
6. **Map the surfaces.** The default rows are `ui`, `api`, `data`, `config`,
   `scripts` and `docs`. Note which ones the change touches; the others stay in the
   matrix, marked as untouched.

## Step 2 — Propose the lenses

Each lens is one kind of check, and the kinds are the matrix's columns:

| Lens | Proposed when |
| --- | --- |
| `works` | always — each acceptance criterion, shown met in a running system |
| `edges` | always — boundaries the change reaches |
| `failure` | always — what happens when something it depends on fails |
| `regression` | always — what it reaches indirectly and did not mean to change |
| `deploy` | the change carries a migration, config or environment variables, infrastructure, or a version bump |

Give each proposed lens a one-line reason drawn from this diff, and give `deploy` a
reason either way: the line that triggers it, or why nothing does.

## Step 3 — Confirm scope before any lens

**No lens pass starts until the user has confirmed the scope.** Once the passes
start, a wrong target or a wrong lens wastes all of them; here it costs one
question.

Ask everything in **one `AskUserQuestion` call of at most four questions**. Each
question confirms what Step 1 worked out rather than asking from blank, and a
question the repository already answered is dropped:

1. **The target** — always asked. The recommended option is the resolved range
   with its size; offer the nearest alternative scope as the other.
2. **The lenses** — always asked. The recommended option is the proposed set with
   its reasons; the others are the core four alone and all five.
3. **The acceptance criteria** — only when there is no feature plan. Recommend the
   derived ones, listed in the question text; the user can type their own instead.
4. **Where they can verify** — always asked, because no repository can say what a
   person has access to. Offer the environments the repo states, or common ones
   when it states none, and say in each description what access it assumes.

The schema allows two to four options per question. Put the recommendation first,
labelled `(Recommended)`, and make each description say what that answer does to
the plan. Where no recommendation is honest, as question 4 often is because only
the user knows what they can reach, put first the option that needs their
knowledge and mark nothing. Do not add an "Other" or "Skip" option: the harness adds a free-text
choice of its own. If `AskUserQuestion` is unavailable, ask the same questions in
one message and wait.

This is not a second Gate 1. There is no file of questions and no "answered": the
user confirms, and the lens passes start.

## Step 4 — Look at the change through each lens

Take the confirmed lenses one at a time, each as its own pass. A pass asks only its
own question and starts again from the change, not from what the last pass found.
Separate passes are what stop the plan becoming one averaged look at the change.

- **`works`** — for each acceptance criterion, what shows it is met in a running
  system rather than in a mocked test: the command to run, the request to send, the
  row to query, the screen to look at. A criterion you cannot turn into a check is
  still recorded, as a check whose title says what is missing for it to be
  verifiable.
- **`edges`** — for each behaviour the change adds or alters, the inputs and states
  at its boundaries: empty, maximum, malformed, duplicated, first run, re-run,
  concurrent use, unusual characters, time zones, missing permissions. Only
  boundaries this change reaches, each naming the line that makes it one.
- **`failure`** — for each thing the change depends on (a service, a file, a config
  value, a network call, a database, a migration), what happens when it is missing,
  slow, wrong, or fails halfway through. The check forces that failure and observes
  the error a user sees, what is logged, and what state is left behind.
- **`regression`** — the callers, shared code, configuration, data and
  documentation the change reaches indirectly. Search for callers at the head
  rather than guessing, and for each one at real risk, the check that shows its old
  behaviour still holds.
- **`deploy`** — what can go wrong in shipping the change even if its code is
  right: migrations and their order, configuration and environment variables that
  must exist, feature flags, version numbers, caches, and how it would be rolled
  back. Checks made before or during the deploy, each saying how you would know it
  had gone wrong.

For each check, note what the template asks for:

- **What to check**, in a phrase.
- **Kind, surface and environment**, from the lists Steps 1 and 3 settled.
- **Who** — `agent` only if an agent with a shell, this repository and the tools
  the user named could do it end to end and read the result; otherwise `human`.
  It is a first guess. Whoever works through the plan has the final say.
- **Steps** concrete enough for someone who did not build the change.
- **Evidence** that can be observed: output, a row, a status code, a screen. Never
  "it works" or "no errors".
- **The file and line** of the change it covers, and **the criterion** it serves.
- **The risk** if nobody checks it.
- **A test that already proves it**, only if a search at the head found one. Never
  name a test you did not find.

Six checks a lens is usually plenty. `works` adds one for each criterion on top,
because every criterion needs a check. A lens with nothing to propose is an honest
result: record it as `ran, nothing proposed`, which is not the same as a lens that
never ran.

Record each lens's outcome as you go. If the user stops a pass part way, that lens
is `not completed`, and its column reads `not assessed`.

**Then merge.** Where two passes proposed the same check in different words, keep
one, with the most concrete steps and the most observable evidence, and give it
every kind it came from. Each kind is a column of the matrix, and a kind dropped
here reads as a lens that found nothing. Never merge checks that verify different
things or serve different criteria.

**Then check the criteria.** Every criterion should now have at least one check. One
that has none is written into the file as uncovered and named in your summary.

## Step 5 — Ask about what you could not work out

The passes turn up things the repository does not say: how to reach an
environment, which credentials or test accounts exist, what seed data looks like,
whether a service runs locally, what a screen should show. Ask about them now,
before writing anything. An answer here makes a check someone can actually do; the
same gap written down as `Unknown` makes one nobody can.

Ask only what changes a check: its steps, its evidence, or who can run it. Use
`AskUserQuestion`, at most four questions per call, grouped by topic. Put the
option you would pick first, labelled `(Recommended)`; where you cannot recommend,
put first the option that needs the user's knowledge and mark nothing. Fold each
answer into the checks it affects. Whatever the user does not know goes into
Preconditions as `Unknown`, naming the checks it holds up.

When there is nothing to ask, say so and go straight to writing.

## Step 6 — Write the QA plan

Write to **`/_qa/<slug>-qa.md`**, creating `/_qa/` if it does not exist. The slug
comes from the branch, the PR or the release: `fix-login-timeout`,
`release-v1-4-0`.

**Every template here marks who each line is for, and the three markers are the
whole rule:**

- **`_(italic parenthetical)_`** — an instruction to you, never copied into the file.
- **`<angle brackets>`** — a placeholder. Replace it with the real content.
- **Anything else** — the file's own text. Write it as it stands.

`QA-1` and `AC-1` are the real first IDs, not samples, so they carry no brackets.

```markdown
# QA Plan: <the target, in a phrase>

## Target
- **Change:** <PR, branch or range> — `<base-sha>..<head-sha>`, <n> files
- **Feature plan:** <its path, or "None — no predicted-versus-actual comparison">
- **Generated:** <YYYY-MM-DD>

| Lens | Outcome |
| --- | --- |
| works | <ran, n checks / ran, nothing proposed / left out by you / not completed> |

_(One row per lens, all five, whether or not it ran. The count is of checks that
carry that kind after the merge.)_

## Acceptance Criteria
- **AC-1** <the criterion> — stated, <its source: plan SC-n, or the user> · <checked by QA-n, … / no check covers it>
- **AC-2** <the criterion> — derived from <the diff / the CHANGELOG entry> · <checked by QA-n, … / no check covers it>

_(Mark every criterion stated or derived, and say which checks cover it. A derived
one never reads as stated, and one no check covers says so.)_

## Preconditions
- **Environments:** <each environment, with where the repo states it>
- **Access:** <credentials, database access, services that must be running>
- **Setup:** <seed data, flags, and how to get the change in front of you>
- **Unknown:** <what the user did not know, and the checks it holds up, or "None">

## Checks

### QA-1 — <what to check, in a phrase>
- **Kinds / surface / environment:** <every kind it carries> / <surface> / <environment>
- **Who:** <agent / human>
- **Covers:** `<file>:<line>` · <AC-n, or "no criterion">
- **Risk if skipped:** <what goes wrong after deploying if nobody checks>
- **Steps:** <concrete steps for someone who did not build it>
- **Evidence it passed:** <the observable result>
- **Already proven by:** <`path/to/test`, so run it / "nothing found">
- **Result:** not run

_(One block per check. Put checks that share setup next to each other, so whoever
works through the plan does the setup once, and number them in that order. The
Result line changes only when someone records what happened: `passed — <evidence>`, `failed — <what happened>`,
or `blocked — <why>`. Never write `passed` without the evidence beside it.)_

## Coverage Matrix

_(One table per environment. Rows are the surfaces and columns the kinds of check,
and a check appears under every kind it carries. A cell lists the QA IDs that
cover it; `none proposed` when that kind's lens ran and proposed nothing for that
surface; `—` when the change does not touch that surface; or `not assessed` when
that kind's lens was left out or not completed. Never leave a cell blank: blank
reads as checked and empty.)_

**<environment>**

| Surface | works | edges | failure | regression | deploy |
| --- | --- | --- | --- | --- | --- |
| ui | <cell> | <cell> | <cell> | <cell> | <cell> |
| api | <cell> | <cell> | <cell> | <cell> | <cell> |
| data | <cell> | <cell> | <cell> | <cell> | <cell> |
| config | <cell> | <cell> | <cell> | <cell> | <cell> |
| scripts | <cell> | <cell> | <cell> | <cell> | <cell> |
| docs | <cell> | <cell> | <cell> | <cell> | <cell> |

## Gaps Against the Feature Plan
- <a check or criterion the plan's tests do not cover> → <the plan section it belongs in>

_(Or "No feature plan — no comparison.", or "None — every check maps to a planned
test.". This section records a gap; it never edits the plan.)_

## Status
`Drafted — <n> checks, none run`

_(Always last, one line. Once a result is recorded it becomes `In progress — <p>
passed, <f> failed, <b> blocked, <r> not run`, and `Complete — <p> passed, <f>
failed, <b> blocked` when nothing is left to run.)_
```

Then tell the user where the file is, how many checks it holds and how many of
those an agent could run, any criterion no check covers, and anything left
`Unknown`. The plan is ready to work through.

## Recording results

Whoever works through the plan records each result on its `**Result:**` line,
editing the file or telling an agent to. An agent asked to run a check runs only
that check and writes what it saw: for a command, the command and its output. A
`passed` with no evidence beside it is not a result.

## Rules

- **Run nothing that changes state.** Reading the change with `git` and `gh` is all
  this skill runs. It executes no check and no test.
- **Never claim coverage nobody found.** A check names an existing test only if a
  search at the head found it, and no check reads as passed without recorded
  evidence.
- **A derived acceptance criterion is always marked derived.**
- **No lens pass before the scope is confirmed** — Step 3, every time.
- **Ask before writing anything down as unknown** — Step 5.
- **A lens that did not run is `not assessed`**, never an empty cell.
- **Write only `/_qa/<slug>-qa.md`.** Never edit a feature plan.
- **The target must be committed**, so the plan names the commits its checks
  describe.
