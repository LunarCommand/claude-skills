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
  runs independent lenses that each propose one kind of check, refutes every
  check before keeping it, and writes a QA plan to /_qa/ in which each check
  says what to do, whether an agent or a human can run it, and what counts as
  evidence that it passed. Not for finding defects in code (adversarial-review),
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

- **It never runs a check, a test, or anything else.** It plans and assesses. The
  person working through the plan, or an agent working for them, runs the checks.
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
  committed.** This is for work about to ship, and committed work lets every agent
  run in its own throwaway worktree, where a stray command cannot touch the user's
  tree. If the user points at uncommitted work, say so and offer to wait while they
  commit it.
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
   `v<number>` tag and `HEAD`. Record both shas: the head is `reviewRef` and the base
   is `baseRef`.
2. **Measure the change.** `git diff --stat <base> <head>` and the changed paths.
   Pass the full diff to the engine when it is small enough to read in one sitting;
   for a large one, pass the stat and the paths and let the lenses read files at the
   ref themselves.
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

## Step 3 — Confirm scope before anything runs

**No agent starts until the user has confirmed the scope.** After the fan-out
starts, a wrong target or a wrong lens costs the whole run; here it costs one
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
the plan. Do not add an "Other" or "Skip" option: the harness adds a free-text
choice of its own. If `AskUserQuestion` is unavailable, ask the same questions in
one message and wait.

This is not a second Gate 1. There is no file of questions and no "answered": the
user confirms, and the run starts.

## Step 4 — Run the engine

Resolve the engine — never guess its path or glob for it — and copy it into your
session scratchpad, because the Workflow tool accepts a `scriptPath` only inside
the working directory and the plugin lives outside every project:

```bash
src=$(adversarial_review_path.sh qa-plan.workflow.js)
cp "$src" "<your scratchpad dir>/qa-plan.workflow.js"
```

Then call the Workflow tool with the copy's path:

```
Workflow({
  scriptPath: "<the scratchpad copy>",
  args: {
    scope: "<the confirmed target, e.g. 'PR #123' or 'v1.3.1..v1.4.0'>",
    context: "<the diff or its stat, the changed paths, and what Step 1 read>",
    criteria: "<each criterion with its ID, marked stated (and its source) or derived>",
    plan: "<the plan's Test Definitions and Coverage, or empty>",
    axes: { surfaces: [<the surfaces>], environments: [<the confirmed environments>] },
    lenses: [<the confirmed lens keys>],
    isolate: true,
    reviewRef: "<head sha>",
    baseRef: "<base sha>"
  }
})
```

The worktrees are cut from the default branch, so `reviewRef` is what delivers the
change to the agents. Pass it every time.

## Step 5 — Write the QA plan

Write to **`/_qa/<slug>-qa.md`**, creating `/_qa/` if it does not exist. The slug
comes from the branch, the PR or the release: `fix-login-timeout`,
`release-v1-4-0`.

Before writing, read what the engine returned:

- **`lenses`** — every lens with its status. One that was `left-out` or `failed`
  means nobody looked, and its matrix column must say `not assessed`.
- **`checks`** — each carries `kinds`, every kind its merged cluster came from,
  and is listed in the matrix under each of them. Map each check's `criterion`
  back to the criteria: one that no check covers must say so in the file and be
  named in your summary, because a criterion nobody checks otherwise vanishes.
- **`unverified`** — checks no verifier returned a verdict on. They are neither
  confirmed nor refuted: include them, marked as unverified, rather than dropping
  real checks on an outage.
- **`refuted`** — checks killed by refutation, each with its reasons. Read them
  before trusting them; a refutation resting on file contents read from the wrong
  tree has killed real findings before. Report the count and anything you revived.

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
| works | <ran, n proposed, k kept / ran, nothing proposed / left out by you / failed> |

_(One row per lens, all five, whether or not it ran. "Kept" counts the checks that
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
- **Unknown:** <anything the run could not determine, or "None">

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

_(One block per check, in the order Risk Ranking sets. A check no verifier judged
gets `(unverified)` after its title. The Result line changes only when someone
records what happened: `passed — <evidence>`, `failed — <what happened>`, or
`blocked — <why>`. Never write `passed` without the evidence beside it.)_

## Coverage Matrix

_(One table per environment. Rows are the surfaces and columns the kinds of check,
and a check appears under every kind it carries. A cell lists the QA IDs that
cover it; `none proposed` when that kind's lens ran and proposed nothing for that
surface; `—` when the change does not touch that surface; or `not assessed` when
that kind's lens was left out or failed. Never leave a cell blank: blank reads as
checked and empty.)_

**<environment>**

| Surface | works | edges | failure | regression | deploy |
| --- | --- | --- | --- | --- | --- |
| ui | <cell> | <cell> | <cell> | <cell> | <cell> |
| api | <cell> | <cell> | <cell> | <cell> | <cell> |
| data | <cell> | <cell> | <cell> | <cell> | <cell> |
| config | <cell> | <cell> | <cell> | <cell> | <cell> |
| scripts | <cell> | <cell> | <cell> | <cell> | <cell> |
| docs | <cell> | <cell> | <cell> | <cell> | <cell> |

## Risk Ranking
**Proposed:** <QA IDs, highest risk first>

_(Becomes **Set by you:** with the order the user gives, once they give it. Never
write it before they do.)_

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

## Step 6 — Set the ranking

The order is the one thing a lens cannot decide: it proposes candidates, and what
must pass before a release is the user's call. Present the proposed order, one line
per check with its risk, and **stop**. When the user gives an order, or keeps the
proposed one, write it as **Set by you:**, reorder the check blocks to match, and
tell them the plan is ready to work through.

## Recording results

Whoever works through the plan records each result on its `**Result:**` line,
editing the file or telling an agent to. An agent asked to run a check runs only
that check and writes what it saw. The skill itself never marks a check passed, and
a `passed` with no evidence beside it is not a result.

## Rules

- **Never run anything.** Every agent is read-only, and the skill executes no
  check, test or command that changes state.
- **Never claim coverage nobody found.** A check names an existing test only if a
  search at the reviewed ref found it, and no check reads as passed without
  recorded evidence.
- **A derived acceptance criterion is always marked derived.**
- **No agent before the scope is confirmed** — Step 3, every time.
- **A lens that did not run is `not assessed`**, never an empty cell.
- **The ranking is proposed by the skill and set by the user.**
- **Write only `/_qa/<slug>-qa.md`.** Never edit a feature plan.
- **The target must be committed**, so every agent can run in its own worktree.
