---
name: qa-plan
description: >-
  Always use this skill when the user wants to know what to test, check or
  verify before deploying, releasing or merging a change that is already built,
  or wants to work through a QA plan. Triggers include "what should I test
  before I ship this", "QA or test plan for PR 123", "pre-deploy checklist",
  "release checklist for v1.4.0", "how do I verify this works", "QA this
  branch", "what could this change break", "give me a checklist to sign off on",
  "run the QA plan", and "carry on with the QA plan". Building a plan reads a
  diff, a PR or a release range and writes a plan to /_qa/ in which each check
  says what to do, who can do it, and what evidence shows it passed. Running one
  agrees with the user who does which check, runs the agent's share and records
  the evidence, then walks the user through the rest one at a time. Not for
  finding defects in code (adversarial-review), planning a feature before it
  exists (feature-planning), or proving a test fails when broken
  (mutation-test).
---

# QA plan skill

Writes the checklist someone works through before deploying a change, then works
through it with them, so the deployment rests on evidence that it works rather
than on confidence. It covers the whole verification surface — running a script,
calling an API, querying the database, clicking through a flow, reading a log —
not only automated tests.

Every check says what to do, who can do it, and what counts as evidence that it
passed, and carries a result line that starts as `not run`. A plan with only the
first two is a to-do list. The evidence and the recorded result are what make a
worked-through plan the justification for a deployment.

The reader may be a second person verifying the work or the author checking their
own. Nothing can enforce the separation, so write every check for someone who did
not build the change, and never assume a second person exists.

It has two modes. Both run in the current session, with no subagents, because
both stop and ask the user things as they go, and a subagent cannot.

- **Building a plan** reads a change and writes the plan to `/_qa/`. That is all
  it does: it runs no check.
- **Running a plan**, in this session or any later one, reads the plan back,
  agrees with the user which checks the agent does and which the user does, runs
  the agent's share and records the evidence, then walks the user through theirs
  one at a time.

## Where this sits

Four skills touch verification. Each answers a different question at a different
moment:

| Skill | When | What it gives you |
| --- | --- | --- |
| `feature-planning` | before the code exists | the automated tests a feature should have, predicted from its requirements |
| `adversarial-review` | before merging | defects in the code, found by trying to break it |
| `mutation-test` | once a test exists | proof that the test fails when what it covers breaks |
| `qa-plan` | before deploying | the checks, manual ones included, that give evidence the built change works, and that evidence once they are run |

## Which mode

- **Build** when the user names a change — a PR, a branch, a range, a release —
  or asks what to test.
- **Run** when the user names a QA plan, or asks to run, work through or carry on
  with one.

When the change the user names already has a plan in `/_qa/`, ask which they mean
before doing anything else. Running it keeps its recorded results. Building again
writes a new file beside it, never over it.

## What it never does

- **Building a plan runs nothing that changes state.** It reads the change and
  plans. It runs no check and no test.
- **Running a plan never deploys, publishes, or changes a shared environment or
  real data on its own.** A check that does stays with the user unless they hand
  it to the agent by name. Everything else a run does can be undone by deleting a
  temporary copy.
- **It never records a result without evidence beside it:** the command and its
  output for a check the agent ran, and what the user saw for one they ran.
- **Running a plan changes nothing in it but Result lines and Status.** A check
  that turns out to be wrong is reported, and rewritten only when the user says
  so. A run that edits its checks to fit what happened turns the plan from a
  prediction into a record of whatever passed.
- **It never edits a feature plan.** It reads `/_plans/` and writes nothing there.
  A gap it finds against a feature plan is recorded in the QA plan with the section
  it belongs to; amending the plan stays the user's decision.
- **It never replaces `mutation-test`.** It can say a check rests on a test nobody
  has proven; proving that test bites is the other skill's job.

## Building a plan

### Input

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

### Step 1 — Resolve the target and read the context

1. **Pin the refs.** Resolve the target to a base and a head commit. For a PR,
   `gh pr view <n> --json baseRefName,headRefOid`. The head is `headRefOid`, never
   the branch name, which may belong to a fork or match a different local branch.
   Check it is here with `git cat-file -e <headRefOid>`; if it is not, ask the user
   before fetching it with `git fetch origin pull/<n>/head`. The base is the merge
   base of `origin/<baseRefName>` and the head. For a release, the two tags; for
   "since the last tag", the highest `v<number>` tag and `HEAD`. Record both shas.
   From here on, read every file at the head with `git show <head>:<path>`: the
   working tree may be on another branch, and a file read from it describes
   different code.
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

### Step 2 — Propose the lenses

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

### Step 3 — Confirm scope before any lens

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
knowledge and mark nothing. Do not add an "Other" or "Skip" option: the harness
adds a free-text choice of its own. If `AskUserQuestion` is unavailable, ask the
same questions in one message and wait.

This is not a second Gate 1. There is no file of questions and no "answered": the
user confirms, and the lens passes start.

### Step 4 — Look at the change through each lens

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

### Step 5 — Ask about what you could not work out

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

### Step 6 — Write the QA plan

Write to **`/_qa/<slug>-qa.md`**, creating `/_qa/` if it does not exist. The slug
comes from the branch, the PR or the release: `fix-login-timeout`,
`release-v1-4-0`. Never write over an existing file, because it may hold recorded
results: if the name is taken, use `<slug>-qa-2.md`, or the next free number, and
say so.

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
`Unknown`. To work through it, they ask for the plan to be run, in this session or
a later one.

## Running a plan

### Input

**A QA plan.** Use the one the user names. Otherwise look in `/_qa/` for a plan
whose name matches the current branch, or the PR or release the user mentions; use
it only if exactly one does, and say which. When the user asks to carry on, look
instead for a plan with some results recorded and some checks still `not run`: that
is the plan being carried on. Use it only if exactly one plan is like that, and say
which. With none or several, list what is in `/_qa/` and ask.

### Step 1 — Build the context

Read before proposing anything. Everything in this step only reads.

1. **Read the whole plan:** its Target, Acceptance Criteria, Preconditions, every
   check, and Status. A file without the template's sections, or with checks that
   have no Result line, is not a plan this skill wrote. Say what is missing and
   stop.
2. **Find where it got to.** A check whose Result line reads anything but `not run`
   already has a result, and a run never repeats it unless the user asks. If any
   do, this is a resumed run: say how many have results, and work only on the
   checks still `not run`.
3. **Read the change at the plan's commits.** Confirm both shas in Target exist
   here with `git cat-file -e <sha>`. If one is missing, ask before fetching it: a
   plan whose commits cannot be read here cannot be run against them. Then read
   `git diff --stat <base> <head>` and the files the checks cite, at the head.
   Compare the head with what is checked out, counting uncommitted changes to
   tracked files (`git status --porcelain`) as a difference: a check that runs this
   repository's code is evidence only about the code it ran. If they differ, say
   so, and plan to run the agent's checks in a throwaway checkout at the head. If
   the branch has moved past the head, say that its newer commits are not covered
   by the plan.
4. **Read Preconditions**, and note each `Unknown` and the checks it holds up.
5. **Find out what this session can reach**, with commands that only read:
   `command -v` for the tools the checks use, `gh auth status`, which keys
   `.agent.env` sets (never their values), and whether the environments the plan
   names are reachable from here. Never run a check to find out whether it can be
   run.

### Step 2 — Agree who does what

Each check's `Who` is the build's first guess. Settle every check still `not run`
against what Step 1 found:

- **The agent's** — this session can do it end to end and read the result itself.
- **The user's** — it needs a screen, a device, an account, a machine or an
  environment this session cannot reach, or a judgment only a person can make.
- **The user's, whatever the plan says** — any check whose steps deploy, publish,
  send something to people, or write to a shared environment or real data. It
  moves to the agent only if the user hands over that check by name.
- **Not doable as written** — its steps do not match the code at the head, or its
  evidence cannot be observed. Say what is wrong with it.

Present the split in one message: the agent's checks, each with what it will run,
in a phrase; the user's, each with why it is theirs; any check whose side differs
from the plan's `Who`; any check not doable as written; and any `Unknown` still
holding a check up. Where a check on one side needs one on the other done first,
say so and propose the order.

Then wait. **Run nothing until the user agrees the split or changes it.** A check
the user takes onto their side is not run by the agent. The split lives in the
conversation, not in the file, so a resumed run agrees it again for what is left.

### Step 3 — Run the agent's checks

Run the agent's checks in the order agreed at Step 2, which is plan order unless
a check waits on one of the user's. Run each as its steps say, and only those.
When the next one waits on a user check, walk the user through that check first,
as Step 4 says, and come back once its result is recorded. Every command runs in
this session, so the user's permission rules see each one.

- **Keep it disposable.** Anything a check needs to create, such as a fixture, a
  scratch file or a throwaway checkout at the head, goes in a temporary directory.
- **Run the head's code, not the original tree's.** A throwaway checkout is not
  enough when the project loads its code from a fixed place: an editable install,
  a configured source root, or a prebuilt or installed package keeps loading the
  original tree. A check that runs this repository's code uses an environment
  built from the checkout, such as a fresh virtualenv with the checkout installed.
  If that cannot be done, the check is `blocked`, with the reason: a pass from the
  wrong tree is evidence about different code.
- **Record each result as soon as the check is done**, before starting the next.
  The file is the record, so a session that stops part way loses nothing written.
- **`passed`** only when what came back is what *Evidence it passed* names. The
  evidence is the command, in backticks, and the lines of its output that show
  the result, quoted exactly, with the exit status. Output longer than a line or
  two goes in a fenced block indented under the Result line.
- **`failed`** when what came back differs, with the same evidence: the command
  and the output that shows what happened.
- **`blocked`** when the check could not run, such as a missing tool or refused
  access, with the reason.
- **Leave secrets out of the evidence.** Before a command or its output goes into
  the file, or in front of the user, replace any credential, token, password, key
  or personal data in it with `<redacted: what it was>`. Write a command with the
  variable a secret comes from, such as `$API_TOKEN`, never its value. The plan is
  a file people read, and may commit.
- **Never change a check's steps to make it pass.** A check whose steps turn out
  to be wrong is reported as in Step 2, and rewritten only if the user says so.
- **If a failure leaves a later check meaningless**, say so and ask before going
  on.

Update Status after each result. Then present the agent's share: each check with
its result and the line of evidence that decided it, failures first.

### Step 4 — Walk the user through theirs

One check at a time, in the agreed order. Give everything needed to do it without
opening the plan:

- **What it checks and why** — its title and its risk, in a sentence.
- **Where** — which machine, environment or account.
- **What to do** — the exact commands to paste. When a check needs more than a few
  commands, write them as a script under `/_qa/<slug>/`, named after the check's
  ID. The script does that check's steps and nothing more, and you say what it
  changes before the user runs it.
- **What they should see** — the expected outcome, and what a failure looks like.

Then wait for their report, and record it on the Result line in their words,
redacted as Step 3 says: what they saw, beside `passed` or `failed`. A report that
does not say what they saw, such as "it worked", gets one question asking for it —
the output, the screen, the row — because a `passed` with nothing beside it is not
a result. A check they cannot do is `blocked`, with their reason. One they skip
stays `not run`.

Update Status after each result, then move to the next check.

### Step 5 — Close out

When every agreed check is done, or the user stops, make sure Status counts every
Result line in the file: `In progress — <p> passed, <f> failed, <b> blocked, <r>
not run`, or `Complete — <p> passed, <f> failed, <b> blocked` when nothing is left
`not run`.

Then tell the user the counts, each failed or blocked check in a line, each check
still `not run`, and each check found not doable as written. Whether to deploy is
the user's call, made from those results. Do not make it for them.

## Rules

For both modes:

- **Never claim coverage nobody found.** A check names an existing test only if a
  search at the head found it, and no check reads as passed without its evidence
  beside it.
- **Never edit a feature plan.**

Building a plan:

- **Run nothing that changes state.** Reading the change with `git` and `gh` is all
  a build runs. It executes no check and no test.
- **A derived acceptance criterion is always marked derived.**
- **No lens pass before the scope is confirmed** — Step 3, every time.
- **Ask before writing anything down as unknown** — Step 5.
- **A lens that did not run is `not assessed`**, never an empty cell.
- **Write only a new `/_qa/<slug>-qa.md`**, never over an existing file.
- **The target must be committed**, so the plan names the commits its checks
  describe.

Running a plan:

- **Build the context and agree the split before running anything** — Steps 1
  and 2.
- **Never deploy, publish, or change a shared environment or real data** unless
  the user handed that check to the agent by name.
- **Change nothing in the plan but Result lines and Status.** A wrong check is
  reported, and rewritten only with the user's say-so.
- **Record each result before starting the next check**, with its evidence.
- **Never write a secret into the plan**: redact it, and say what it was.
- **Never rerun a check that has a result** unless the user asks.
- **Write scripts for the user only under `/_qa/<slug>/`.**
