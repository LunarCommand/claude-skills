# Claude Skills Toolkit

A complete, working [Claude Code](https://claude.com/claude-code) setup for
building AI agents locally — with the observability, planning discipline,
review depth and task tracking you'd usually only have in production.

The approach is **prod-local**: run the same observability stack on your machine
that you'd run in production, so debugging an agent means querying real traces
and logs instead of adding print statements. Around that sit a plan-first
workflow with explicit human gates, and a review pass that reasons about the
whole system rather than just the diff.

It's a system, not a pile of prompts — the skills, the workflow they assume, and
the settings that let them run cleanly are built to fit together. Install it in
one command and you get the whole setup; take any single piece on its own if
that's all you want.

## Contents

- [How the skills fit together](#how-the-skills-fit-together)
- [What's inside](#whats-inside)
- [Prerequisites](#prerequisites)
- [Install](#install) — [from GitHub](#from-github),
  [from a local clone](#from-a-local-clone)
- [Per-project setup](#per-project-setup)
- [Running the scripts without a prompt each time](#running-the-scripts-without-a-prompt-each-time)
- [What an adversarial review costs](#what-an-adversarial-review-costs)
- [When *not* to use this](#when-not-to-use-this)
- [Things that surprise people](#things-that-surprise-people)
- [Never do this](#never-do-this)
- [How a skill works](#how-a-skill-works)

## How the skills fit together

Each skill stands alone, but they were built as one loop: decide, build, break
it yourself, answer the humans, then gather the evidence before it ships.

```mermaid
flowchart TD
    idea(["an idea, a PRD, or a bug you traced"])
    fp1["<b>/lunar:feature-planning</b><br/>writes _reqs/&lt;slug&gt;.md<br/><i>then walks you through its questions,<br/>or you answer them in the file</i>"]
    g1{{"GATE 1 &nbsp; reply <b>answered</b>"}}
    fp2["<b>/lunar:feature-planning</b> continues<br/>writes _plans/&lt;slug&gt;-plan.md<br/><i>phases, tests, invariants, coverage</i>"]
    g2{{"GATE 2 &nbsp; reply <b>approved</b> to build now<br/>or <b>accepted</b> to stop here"}}
    impl["<b>implementation</b><br/><i>phase by phase, each phase's tests run before the next</i>"]
    dbg["<b>/lunar:hyperdx</b> &middot; <b>/lunar:langfuse</b><br/><i>when it misbehaves, query real traces<br/>instead of adding print statements</i>"]
    adv["<b>/lunar:adversarial-review</b><br/><i>try to break it before a human sees it</i>"]
    pr(["open the PR"])
    prr["<b>/lunar:pr-review</b><br/><i>triage review comments one at a time</i>"]
    g3{{"GATE 3 &nbsp; approve each reply before it posts"}}
    qa["<b>/lunar:qa-plan</b><br/>writes _qa/&lt;slug&gt;-qa.md, then runs it with you<br/><i>the checks to work through before it ships,<br/>each with the evidence it needs</i>"]
    merge(["merge"])
    tasks["<b>/lunar:gh-tasks</b><br/><i>what's next, and what got deferred<br/>on a board that outlives the machine</i>"]

    idea --> fp1 --> g1 --> fp2 --> g2 --> impl --> adv --> pr --> prr --> g3
    g3 --> qa --> merge
    impl --- dbg
    merge --> tasks --> idea

    classDef skill fill:#1f3a5f,stroke:#4a7fb5,color:#e8f0f8
    classDef gate fill:#5c3a1a,stroke:#c98b3a,stroke-width:2px,color:#fdf0dd
    classDef artifact fill:#3a3a3a,stroke:#888,color:#eee

    class fp1,fp2,impl,adv,prr,qa,dbg,tasks skill
    class g1,g2,g3 gate
    class idea,pr,merge artifact
```

Every gate takes a different word, so one cannot be mistaken for another and
nothing crosses on momentum.

## What's inside

Three layers, meant to be used together.

### 1. Skills

`/`-invokable tools Claude Code loads on demand, grouped by the concerns
above. Each also triggers from a plain description — the slash form is just the
explicit way to reach for one. It is `/<name>` on the clone and hand-copy
routes, `/<name>:<name>` via the marketplace.

**Observability** — the prod-local half: real traces and logs from a stack you
run yourself.

#### `/lunar:hyperdx` — logs and traces, Lucene syntax

**Use it for:** an agent misbehaving where you would otherwise start adding
print statements.

```
/lunar:hyperdx errors from the checkout worker in the last hour
```

Runs the bundled CLI against HyperDX cloud or a local instance in Docker, and
never raw `curl`:

```bash
hdx_query.sh --query "level:err"
hdx_query.sh --local --table traces --query "SpanName:call_model"
```

#### `/lunar:langfuse` — LLM traces, observations, sessions, scores, prompts

**Use it for:** inspecting what a model actually received and returned, on a
self-hosted or cloud Langfuse.

```
/lunar:langfuse show me the traces for session abc123
```

```bash
langfuse_query.sh traces --limit 5
langfuse_query.sh trace <trace-id>
```

It detects the server's API generation itself and adapts to either the legacy
v1 REST API or the v4 read API, which differ enough that a query written for
one returns nothing on the other.

**Planning** — decide before you build.

#### `/lunar:feature-planning` — think before building

**Use it for:** anything non-trivial. A feature, a bug you have traced, a
refactor with consequences.

```
/lunar:feature-planning _reqs/csv-export.md
/lunar:feature-planning I want to add CSV export to the reports page
```

A file or a plain description both work. It writes `_reqs/<slug>.md` — what you
asked for, plus its own analysis: what is strong, what worries it, the holes in
your requirements, and alternatives worth considering — each worry, hole and
alternative carrying an ID, and a recommendation wherever one can honestly be
made — then `_plans/<slug>-plan.md` with phases, tasks carrying `P<phase>.<task>`
IDs, enumerated tests (`T-<n>`), invariants (`INV-<n>`), and a coverage table
proving every invariant and success criterion maps to a test. The identifiers
exist so a commit message or a review comment can name one thing unambiguously —
prose gets reworded, IDs do not.

Two gates, two different words. **Gate 1** is that analysis in `_reqs/<slug>.md`.
It offers to walk you through the items one at a time, each with its recommendation,
or you fill in the `A:` lines yourself — either way the answers land in the file and
you reply `answered`. **Gate 2** has two exits:
`approved` means the plan is right *and* start building; `accepted` means the plan
is right but stop here. No code is written before `approved` — which is what lets
you say "good plan, not yet" without interrupting a run already writing code.

**Review** — catch what a diff-scoped bot structurally can't.

#### `/lunar:adversarial-review` — try to break it before a human does

**Use it for:** before you open the PR, or before you merge. Not a style check —
independent lenses hunt for what *breaks*, and each finding must survive an
attempt to refute it before you ever see it.

```
/lunar:adversarial-review
/lunar:adversarial-review PR #123
/lunar:adversarial-review app/services/payments.py — focus on rollback semantics
```

Given nothing it reviews the uncommitted work, or the branch against its merge
base if the tree is clean. It reports blocker / should / nit, and says so when
it found nothing. Read [what it costs](#what-an-adversarial-review-costs) before
the first PR-sized run.

#### `/lunar:mutation-test` — are these tests real?

**Use it for:** a test, fixture or guard you just wrote and want evidence for,
rather than a green run you have to take on trust.

```
/lunar:mutation-test is that new fixture actually asserting anything
/lunar:mutation-test prove the retry guard fails when I break it
/lunar:mutation-test the changed lines in PR 123
```

A green test run is the null result: a dead assertion and a live one produce
identical output. This breaks the behaviour on purpose and confirms the test goes
red — and reads the failure message, because a test that dies on an import error
never reached the claim.

It reports and does not fix, deliberately: a test written to kill a mutant tends
to test the mutant rather than the behaviour. It also answers "is this code dead?"
on evidence — delete it, run the tests, see what breaks.

**Two paths.** The default runs one claim at a time in your tree, which is the
right answer for code you just wrote — a worktree cannot hold uncommitted work.
For a PR or a diff there is a scoped path: it resolves which lines actually
changed, and gives you a throwaway checkout at the revision you name, with the
baseline confirmed green before you touch it. Your own files are never involved.

**It is not automated, and it is not a sweep.** Nothing applies a mutation or
scores it for you — choosing the edit and reading the result stay yours, exactly
as on the manual path. What the scoped path adds is the shortlist and the safe
place to work. There is no coverage map either: you pick the lines that carry
real risk.

#### `/lunar:qa-plan` — what to check before it ships

**Use it for:** a built change you are about to deploy — a PR, a branch, a
release — when you want a checklist to work through and evidence that it works,
not only a green CI run.

```
/lunar:qa-plan PR #123
/lunar:qa-plan what should I test before releasing v1.5.0
/lunar:qa-plan this branch, with _plans/csv-export-plan.md as context
/lunar:qa-plan run _qa/release-v1-5-0-qa.md
```

It reads the change, and the feature plan if there is one, then asks up to four
questions before going further: the target, which kinds of check to look for,
the acceptance criteria when no plan states them, and where you can actually
verify. It then looks at the change once for each kind of check — does it work,
edge cases, failure modes, what it might break, and the deploy itself when the
change carries config or a migration. Before writing anything, it asks you about
whatever the repository does not say, such as how to reach an environment or
which test accounts exist.

The result is `_qa/<slug>-qa.md`. Every check says what to do, whether an agent
or a human can run it, and what counts as evidence that it passed, and its result
line starts as `not run`. A matrix shows which surface and kind of check each one
covers, and says `not assessed` wherever nobody looked.

Building the plan runs nothing. Running it, in the same session or a later one,
is a second step: it reads the plan and the change, tells you which checks it can
do itself and which need you, and waits for you to agree. It then does its share
and shows you the evidence, and walks you through yours one at a time, with the
commands to run, or a script it writes under `_qa/<slug>/`, and what you should
see. Each result goes on the check's result line as it happens, with its
evidence: the command and its output, or what you saw, with any secret in them
redacted. A run never deploys, publishes or touches shared data unless you hand
it that check by name, and it changes nothing in the plan but the results and the
status line, so a stopped run picks up at the first check still `not run`. Say
"carry on with the QA plan" and it finds the plan you were part way through.

Both steps work in your session, with no subagents.

#### `/lunar:pr-review` — work through review comments

**Use it for:** any PR with unresolved threads, from a human or a bot.

```
/lunar:pr-review 123
```

It walks the threads one at a time, showing the comment, its verdict, the
reasoning, and the exact reply it proposes — then stops. You answer `yes`,
`edit` or `skip` per comment; nothing is posted or resolved without that. It is
allowed to disagree with a reviewer, and should.

**Tracking** — keep the queue somewhere that survives the machine.

#### `/lunar:gh-tasks` — the work queue, on GitHub

**Use it for:** "where are we", "what's next", "what am I blocked on" — a
project's follow-ups and deferred decisions, kept as GitHub issues on a GitHub
Project instead of a scratch directory that exists on exactly one workstation
and has no history.

```
/lunar:gh-tasks where are we
/lunar:gh-tasks show me task 22
```

```bash
gh_tasks_board.sh --state open
gh_tasks_show.sh 22
gh_tasks_add.sh --title "..." --field "Status=Todo"
gh_tasks_update.sh 22 --status "In progress" --note "..."
gh_tasks_update.sh 22 --title "..." --milestone "v2.0" --note "why it moved"
gh_tasks_close.sh 22 --reason completed --note "..."
gh_tasks_move.sh 22 --top
gh_tasks_field.sh --field "Release" --add-option "next release"
```

It finds the board by the link between it and your repository, so there is
usually nothing to configure. **It reads, adds, updates, closes and reorders
tasks, and adds options to a field.** It says plainly what it will not do —
reopen a closed task, rewrite a body, clear a parent — rather than improvising.

A write into a public repository refuses unless you pass `--public-ok`, since an
issue is exactly as public as the repository holding it. Board metadata is
judged by the board instead. A move has no such flag, since reordering
publishes nothing. A change to board fields alone needs it only when the board
itself is public, or when it sets Status on an open issue and the board's
Auto-close workflow is on, or the script cannot tell whether it is, since that
workflow closes the issue. Adding a task to a public board needs it too when the
add writes a field there: one set with `--field`, or the Status the board's
"Item added to project" workflow sets when it is on, or might be. So does
closing a task held by any public
board whose "Item closed" workflow is on, or might be, since that workflow sets
the task's Status there. All five writers take `--dry-run`, which resolves every
name and value and prints what it would send without sending it.

A task's status is its issue's own status, which GitHub keeps apart from any
board's Status field, and both readers report it. `--status` sets it to one that
keeps the issue open; the board's Status stays a field like any other. A status
that closes the issue is a close, so it goes through `gh_tasks_close.sh`, which
gives the issue the status matching its reason. GitHub marks issue statuses as a
preview, so when either reader fails while asking for them it reads again
without them, with a warning. A `--status` run that cannot read them stops
instead, with nothing written.

Closing posts its note before it closes, so the reason is in the task's history
and not only in its state. There is no reopen, by design: an undo would make a
close feel cheap, and it is the one write here that cannot be taken back.

Two things are worth knowing before you point it at a board. An issue is exactly
as public as the repository it lives in, whatever the board's own privacy says —
a private board hides the board and its field values, not its items. And the order items appear in is
the board's own manual position, the one you set by dragging; it is not a field,
so a view with a sort applied stops showing it.

What it reads, it reports honestly: how many items it did not see, which fields
it could not decode, which per-item lists were capped, and whether the board
changed while it was being paged. Those land in a `warnings` array the skill is
told to repeat verbatim, because a queue tool that quietly shows you part of the
queue is worse than one that refuses.

It needs one token scope ordinary `gh` auth does not include, and tells you the
exact command if it is missing.

#### `/lunar:setup` — is this thing on?

**Use it for:** "why does it ask permission every time", "command not found",
"did the update work", "the skill is broken". Most of those are an unmerged
permission template or a session older than the install, and one pass separates
them.

```
/lunar:setup check my install
/lunar:setup why does gh-tasks keep prompting
```

```bash
lunar_doctor.sh          # the report
lunar_doctor.sh --raw    # without redacting $HOME to ~
```

It is read-only and always exits 0 when it ran — the findings are the result,
not the exit code. It reports the loaded copy and its version, the install
record, your permission rules against the shipped template, the user CLAUDE.md,
this project's `.agent.env`, and every command the skills shell out to.

Two things it does differently on purpose. It **does not refuse when a
dependency is missing**, because a diagnostic that exits 127 has refused to
answer at the moment it was most needed; it reports the absence and carries on.
And it **redacts `$HOME` by default**, with `.agent.env` reported by key name
and no values, so the output can be pasted straight into an issue.

The skill also drives the one script here that **writes**: `lunar_install.sh`
merges the permission template into `~/.claude/settings.json`, which is the
finding the report can state and not fix. It reports by default and writes only
under `--apply`, and its output is **not** redacted — the diff is a slice of
your own settings file, so it stays in the terminal. ["Running the scripts
without a prompt each time"](#running-the-scripts-without-a-prompt-each-time)
covers what it merges and what it refuses.

### 2. The recommended user CLAUDE.md

**Use it for:** making Claude stop and wait at the points you would want to be
asked, instead of discovering afterwards that it committed.

`plugin/install/user/CLAUDE.md` is the plan → implement → test → hand-off loop the
skills assume, with gates where you review before anything is committed or
pushed. It carries the house style they are tuned to as well: how replies are
written, commit messages, branch naming, PR summaries, releases, and code
comments.

Adopt it as your global `~/.claude/CLAUDE.md`, or lift the parts you want.
Installing the plugin does not write it for you, and cannot — see
[Install](#install).

### 3. The config templates

**Use them for:** stopping every script call from asking permission, and pointing
the observability skills at your stack.

Three of these the skills need. Two are one person's opinion, kept in their own
files so the line stays visible — nothing in those two is required to use
anything here.

**What the skills need:**

- **`plugin/install/user/settings.json`** — the permission rules, merged into
  `~/.claude/settings.json` once per machine. The plugin installs at user scope,
  so its permissions belong there too; a per-project copy would mean re-approving
  the same toolkit in every repository. It is scoped to this toolkit and nothing
  else, which is what makes that safe.
- **`plugin/install/user/gh-tasks.conf`** — optional, and most projects need none of
  it. `gh-tasks` finds a board through the link between it and your repository;
  this names one for the case GitHub will not let you link, where the board and
  the code live under different owners. A row here wins over a link, so it also
  overrides a board that was found that way.
- **`plugin/install/project/.agent.env`** — the one genuinely per-project file: the
  endpoints and API keys `hdx_query.sh` and `langfuse_query.sh` read, loaded from
  the project root.

**Opinion, and safe to skip entirely:**

- **`plugin/install/user/settings.optional.json`** — the rest of one
  `~/.claude/settings.json`: empty commit and PR attribution, which is the
  setting behind what `plugin/install/user/CLAUDE.md` asks for in prose; notification
  preferences; and two that cost money on the account that adopts them. It
  carries no `permissions` key, and `validate.sh` asserts that, so the file
  above stays the only one here that grants anything.
- **`plugin/install/project/settings.json`** — project-scope permissions, for
  `<project>/.claude/settings.json`: the tool grants, two example stacks' test
  and lint commands, and a `deny` block. The stack commands and the `deny` paths
  are examples the file tells you to replace with your own. It repeats the user
  file's `ask` and `deny` lists deliberately, and `validate.sh` asserts it stays
  in step. This file is checked in and the user file is not, so on a clone where
  nobody merged the user file it is the whole policy — and it grants `Read`,
  `Edit` and `Write` wholesale. Grant `Read` with no `deny` and an agent reads
  `~/.ssh` and your shell history with nothing in the way. Which rules actually
  bind what, and why the file grants no general-purpose shell reader, is in
  [what a permission rule actually
  matches](#what-a-permission-rule-actually-matches).
  `defaultMode` is absent for a related reason: set it to `auto` and that `ask`
  list stops being a second record of a decision and becomes the only thing that
  asks.

## Prerequisites

Claude Code, plus whatever the skills you actually use shell out to. You get all
nine either way — nothing here is installed piecemeal — so a missing dependency
only matters when you reach for that skill:

| Skill | Needs |
| --- | --- |
| **hyperdx** | `jq`, plus `curl` for cloud mode or `docker` for local mode |
| **langfuse** | `curl`, `python3` |
| **pr-review** | `gh`, authenticated via `gh auth login` (no `jq` — gh has its own) |
| **gh-tasks** | `gh`, plus the `project` token scope: `gh auth refresh -s project` |
| **setup** | nothing required; reports whatever of `jq`, `curl`, `python3`, `docker` and `gh` is absent |
| **adversarial-review** | nothing beyond Claude Code |
| **feature-planning** | nothing beyond Claude Code |
| **mutation-test** | nothing beyond Claude Code |
| **qa-plan** | nothing beyond Claude Code; `gh` to name a PR as the target |

Each script checks its own dependencies first and names what's missing, rather
than failing partway through a query.

## Install

Everything here is one plugin, `lunar`. Installing it gets all nine skills,
and each is invoked as `/lunar:<name>`.

There are two ways to point Claude Code at it, and **you can only have one at a
time.** Not a recommendation — a constraint. Both routes register a marketplace
named `lunar-skills`, `claude plugin marketplace add` has no flag to rename one,
and a second registration under the same name cannot coexist with the first. So
the choice is which route you want, and switching means removing the other.

### From GitHub

```
/plugin marketplace add LunarCommand/claude-skills
/plugin install lunar@lunar-skills
```

Claude Code copies the plugin into a versioned cache. Updates arrive through
`/plugin marketplace update lunar-skills`, and only when the version changes —
third-party marketplaces do not auto-update. That refresh is the whole update:
it installs the new version with no separate offer to accept. Restart Claude
Code, and `lunar_doctor.sh` then shows the version you have and the commit it
came from.

### From a local clone

Use this if you want to change the skills, or track `main` rather than releases.
The clone **is** the install — there is no separate installed copy to keep in
step with it, which is the whole point of this route.

```bash
git clone https://github.com/LunarCommand/claude-skills.git
```

Then, in a Claude Code session:

```
/plugin marketplace add /absolute/path/to/claude-skills
/plugin install lunar@lunar-skills
```

**If you already installed from GitHub, remove that first** — the names collide
and there is no override:

```
/plugin uninstall lunar@lunar-skills
/plugin marketplace remove lunar-skills
```

Claude Code loads the checkout in place, so editing a `SKILL.md` or a script and
running `/reload-plugins` makes the change live in the session — no reinstall and
no restart. A script edit is live immediately, since `PATH` points at the real
file.

`/plugin install` also writes an inert snapshot under `~/.claude/plugins/cache/`,
pinned to the commit you installed from. Nothing loads from it, but it exists, so
if you ever need to know which copy is running, ask:

```
adversarial_review_path.sh adversarial-review.workflow.js
```

It reports for whichever copy contains it, which is the whole reason it exists.

### What neither route applies

Both routes put the permission rules and the recommended user CLAUDE.md on your
machine — they ship inside the plugin, under `install/` in whichever copy you
installed. Neither route *applies* them. `plugin.json` has no permissions field,
there is no plugin-shipped settings layer, and nothing auto-loads a CLAUDE.md, so
applying them stays a separate, deliberate act. For the permission rules,
`lunar_install.sh` is that act: it shows what merging the template would change
and writes only when you pass `--apply`. The CLAUDE.md is yours to merge. See
[Running the scripts without a prompt each time](#running-the-scripts-without-a-prompt-each-time)
and [`plugin/install/user/CLAUDE.md`](plugin/install/user/CLAUDE.md).

Per-project config is separate again — see [Per-project setup](#per-project-setup).

### Checking it worked

Type `/lunar:` in a session; the nine skills should complete. If they do not, the
plugin is not loaded, and no amount of permission tinkering will help.

`which hdx_query.sh` is **not** a useful test. Claude Code puts the plugin's `bin/`
on its own Bash tool's `PATH`, not on your login shell's, so `which` finds nothing even when
everything is working. Ask Claude to run `hdx_query.sh --help` instead: `command
not found` means the plugin is not loaded, and a permission prompt means it is
loaded but the rules below are not merged.

### Per-project setup

Each project that uses the **hyperdx** or **langfuse** skills needs an
`.agent.env` in its root. If you cloned the repo, copy the template:

```bash
cp path/to/claude-skills/plugin/install/project/.agent.env <your-project>/.agent.env
```

If you installed from GitHub you have no clone, so fetch it directly — or just
create the file by hand, since it is only these keys:

```bash
curl -o <your-project>/.agent.env \
  https://raw.githubusercontent.com/LunarCommand/claude-skills/main/plugin/install/project/.agent.env
```

```
# hyperdx
HYPERDX_MODE: local            # or: cloud
OTEL_SERVICE_NAME: your-service-name
HYPERDX_LOCAL_API_KEY: your-personal-api-key
HYPERDX_CONTAINER: hdx-local

# langfuse
LANGFUSE_BASE_URL: http://localhost:3000
LANGFUSE_PUBLIC_KEY: pk-lf-...
LANGFUSE_SECRET_KEY: sk-lf-...
```

### Running the scripts without a prompt each time

The bundled scripts are on the Bash tool's `PATH`, so the permission rules
approve them by bare name. Without those rules every script call prompts — which
reads as the skill being broken when it is only unapproved.

**Nothing applies them on its own.** `plugin.json` has no permissions field and
plugins cannot ship a settings layer. A plugin that could pre-approve its own
scripts would be granting itself the consent the prompt exists to collect. The
file ships with the plugin, so it is already on your machine — that is a copy to
read, not a rule in force.

Applying it is one command, and it is deliberately not a quiet one:

```bash
lunar_install.sh            # what it would change, as a diff; writes nothing
lunar_install.sh --apply    # merge it, after backing the file up
```

It appends to `permissions` and touches nothing else, keeps your formatting by
editing as text, and verifies the result against the original before it replaces
anything — a merge that did not come out as planned writes nothing. It skips a
rule your file already has in a different list, because `deny > ask > allow`
means adding it would quietly change which one applies. If your settings file is
a symlink into a dotfiles repo, the file it points at is what changes. And it
prompts every time, because it ships with no rule of its own: the rule would live
in the file it writes. `/lunar:setup` drives it and reads the result.

**A permission classifier may stop the agent running `--apply` at all**, on the
grounds that a change to the permission file is a change to the agent's own
oversight. That has happened, and it is the same reasoning that keeps the script
off the allowlist. Run it yourself with `! lunar_install.sh --apply` from inside
the session, and restart afterwards. The `!` prefix matters: `plugin/bin` is on
the Bash tool's `PATH`, not your shell's, so the bare name in an ordinary
terminal is `command not found` — which in this toolkit means "the plugin is not
loaded" and would send you after the wrong problem. From a real terminal, use the
absolute path that `lunar_doctor.sh` prints on its `loaded from` line. The skill
tells the agent to hand the command over rather than find another way in.

The first command exits 1 when there is still something to add and 0 when there
is not, so a report on an unmerged file exits 1. That is the report working, not
failing: the status describes the file rather than the run. A refusal — a shape
it will not edit — is exit 3, and says why on stderr.

[`plugin/install/user/settings.json`](plugin/install/user/settings.json) is the whole set, and
nothing beyond it. It merges into `~/.claude/settings.json`. User scope, not a
per-project copy: the plugin installs once per machine, so its permissions belong
at the same scope, and copying it per project means re-approving the same toolkit
in every repository. That is only safe because the file is narrow, which is the
point of keeping it minimal:

- **the bundled scripts**, by bare name — every one except two, each left out on
  purpose. `mutation_test_worktree.sh` takes a command string that reaches
  `bash -c` verbatim, so any rule approving it would approve the wrapper rather
  than what it runs; it runs once per session, so the prompt is cheap and shows
  you the exact command. `lunar_install.sh` writes this very file, so a rule
  approving it would be the toolkit pre-approving the one script that grants the
  toolkit its permissions.
- **`gh repo view` / `gh pr view`** — pr-review reads the repo and PR in Step 1
- **read-only git** — `status`, `diff`, `log`, `show`, `ls-files`, `ls-tree`,
  `merge-base`, `branch -a --contains`, `submodule status`: what
  adversarial-review reads to scope a review and to check a finding against the
  reviewed ref
- **`mkdir`, `tar czf`, `diff`** — the safety snapshot adversarial-review takes
  before reviewing a dirty tree, and the compare that proves the tree survived.
  `tar czf` rather than `tar`, so the rule covers writing an archive and not
  unpacking one

The `ask` list is the other half, and it is deliberately broader than the rule
above. An `allow` rule has to trace to a command a shipped skill runs, because a
grant you did not need is a grant you did not want. An `ask` rule grants
nothing: listing one costs a prompt, and leaving one out costs nothing right up
until a broad `allow` rule of your own or auto mode would have let the command
through unasked — which is the moment it was for. So it covers the class, not
the subset these skills happen to call.

What it holds: the operations the recommended workflow's never-without-an-ack
rule names, the two its Releases section says to confirm before, and the tree-
or history-mutating git commands adversarial-review's own instructions forbid.
Prose in a skill is an instruction an agent should follow; a prompt here is one
it cannot quietly skip.

Four entries carry their own reason. `git submodule foreach` takes an arbitrary
command string, so it asks even though the snapshot genuinely runs it. `rm`,
`git worktree remove` and `git worktree prune` rest on a point worth stating
once: **a rule matches what the agent types into the Bash tool, not what an
approved script runs inside itself** — so the `rm` calls and worktree teardowns
inside these scripts are untouched, and what matters is that no `SKILL.md` asks
the agent to run either. `prune` is listed for the reason the runner itself
gives for never calling it: it is repo-wide, and would deregister an unrelated
worktree of yours whose directory is merely unavailable.

`curl` and `wget` are a deliberate trade. The hyperdx and langfuse skills forbid
reaching past their scripts for data and tell the agent that doing so *triggers
a permission prompt* — only true while something makes it true. The cost is a
prompt on langfuse's documented fallback for fetching public docs, which that
same section already says to prefer `WebFetch` over.

The `deny` list is the environment, and only the environment: `env`, `printenv`,
`set`, `export`, `export -p`, `declare -p`, `declare -x`. These scripts read
their API keys from the environment, so `env` prints a live key into the
transcript — and a transcript is not somewhere a key can be withdrawn from.
`env`, `set` and `export -p` are matched *exactly* rather than as prefixes, for
the reason below.

Credential directories and shell histories are deliberately **not** denied.
Denying a path at user scope asserts a filesystem policy over every repository
you open, and no shipped skill traces to one. That decision belongs at the
project scope, in the template described [above](#3-the-config-templates).

Nothing else is **granted**. No `defaultMode`, no tool-level grants like `Write`
or `Edit`, no rules for tooling this repo does not ship — those are yours to
decide, and a toolkit has no business asserting them on your behalf.

### What a permission rule actually matches

Everything here and in both templates depends on these, and two of them are not
what they look like. [Claude Code's permissions
reference](https://code.claude.com/docs/en/permissions) is the authority; this
is the part that governs these files.

- **A Bash rule approves a command *name***, matching whatever `PATH` resolves
  it to rather than a specific file — which is why the shipped script names are
  distinctive enough not to collide with anything you are likely to have.
- **`Bash(cmd:*)` is a prefix; `Bash(cmd)` is exact.** The bare form is why
  `env`, `set` and `export -p` are denied exactly: `env` alone dumps the
  environment, while `env FOO=bar cmd` is ordinary use a prefix rule would
  refuse. `printenv` is the reverse — `Bash(printenv *)` requires an argument
  and so allows bare `printenv`, the dumping form — so it is a prefix rule. Do
  not "fix" either to match the other.
- **Only `Read(path)` and `Edit(path)` match a file operation.**
  `Write(path)`, `Glob(path)` and `Grep(path)` are accepted by the parser and
  then silently never matched, so they protect nothing and their absence is not
  a gap. `Read` is applied best-effort to `Grep` and `Glob`, and also covers
  `Edit` and `Write` on the same path; `Edit` is listed alongside it only
  because `NotebookEdit` is not covered by `Read`.
- **A path deny reaches a Bash command Claude Code can analyze** — `cat`,
  `head`, `tail`, `sed`, `tee`, redirection targets — but not a command that
  reads without naming the file, such as `grep -r key ~`, and not a script that
  opens files itself. That gap is the reason to grant no general-purpose shell
  reader: whether the deny applied would depend on the shape of a command line.
- **Precedence is `deny` > `ask` > `allow`**, so a rule in two buckets resolves
  to the stricter one rather than conflicting.

## What an adversarial review costs

A PR-sized run typically costs **1.5 to 3 million tokens**. That is a meaningful
slice of a session limit spent on one command, so check what you have left
before starting one.

The cost is not obvious from the outside, because the skill escalates: for
anything PR-sized it hands off to a multi-agent workflow where every lens runs
as its own agent, findings are merged, and each survivor is then put to further
agents that try to refute it. A review of a single diff in *this* repository ran
56 agents. Token cost tracks the lens count and how many findings survive far
enough to be verified, so a change that turns up a lot of real defects costs
more than a clean one.

Because cost tracks the lens count, `targetKind` is the lever that matters —
scoping a pure code change to `code` drops two of the seven lenses, and they are
two that had nothing to find in code anyway:

| `targetKind` | lenses | use for |
| --- | --- | --- |
| `code` | 5 | a pure code change |
| `spec` | 4 | a spec, RFC, or design doc |
| `any` (default) | 7 | anything mixing code with specs or docs |

`security` and `whats-missing` are deliberately untagged and run for every
target — a skipped security lens reads as "no security findings" when it means
nobody looked.

A stopped run can be resumed and completed agents replay from cache rather than
re-running, but only within the same session. If you hit your limit the session
ends, and in practice you start over.

Two moments where it earns the cost: **immediately before opening the PR**,
while findings are still cheap to act on and no reviewer has spent time yet, and
**alongside an automated reviewer** once the PR is open, since they look for
different things and running both means one round of fixes rather than two.

What is not worth it: a single-file change, anything you would call trivial, or
re-running it after a small fix. For a single file it runs inline and cheaply —
scope it to the file rather than the PR when that is all you need.

## When *not* to use this

Gates and multi-agent reviews are real overhead, and applying them to everything
is the failure mode to watch for.

- **feature-planning** earns its two gates when the work has phases, touches
  data integrity, or would need a diagram to explain to someone else. A change
  you could describe in one sentence does not need a plan file.
- **adversarial-review** is for changes whose defects survive ordinary review —
  concurrency, partial failure, money moving twice. See the costs above.
- **hyperdx** and **langfuse** assume you have a stack to query. If you have no
  traces, there is nothing for them to read.

If you are unsure whether a change warrants the full loop, it probably does not.

## Things that surprise people

**"The bare command isn't found."** The plugin's `bin/` reaches the Bash tool's `PATH` through
the plugin, so `command not found` means the plugin is not loaded — check
`/plugin` — rather than that anything is wrong with the script. And `which` never
finds these, because that `PATH` belongs to the Bash tool rather than your login
shell.

**"It wrote its questions to a file instead of asking me."** That is
`feature-planning`'s first gate, and it is deliberate. Answers in a file are
reviewable, greppable, and survive the session. It will offer to walk you through
the items one at a time — a thirty-item file is faster answered out loud — but the
answers still go in the file, which is the part that matters.

**"The review is taking forever."** For anything PR-sized it is meant to. It
escalated to the background workflow and is running dozens of agents.

**"It disagreed with a reviewer."** By design. `pr-review` is explicitly allowed
to push back, and should — a comment that is wrong gets a reply explaining why,
not a change made to clear the queue. Check its reasoning; if it is wrong, say
so and it will change.

**"A script failed, so Claude rewrote it."** It should not. Every skill says a
failing bundled script is to be fixed, not worked around with raw `curl` or
`gh api`. If you see that happening, the script's error message is the bug
report.

## Never do this

**Do not run any of this with `--dangerously-skip-permissions`.** It bypasses
the `ask` and `deny` lists, not just trust prompting — and the `ask` list is
where this toolkit puts the destructive git commands `adversarial-review`'s own
instructions forbid. A review skill with unrestricted shell access can revert
uncommitted work. That is not hypothetical; it is why the snapshot-and-compare
step in `adversarial-review` exists.

**Do not try to run both install routes at once.** You will not get far, which
is the kindest version of this problem: the collision is on the *marketplace*
name rather than the plugin name. Both routes register `lunar-skills`, and
`marketplace add` offers no way to rename one, so the two are mutually exclusive
per machine. Switch with `/plugin uninstall lunar@lunar-skills` then
`/plugin marketplace remove lunar-skills`, and register the other.

Worth knowing before you plan around it: this bites the consumer who later wants
to contribute. Installing from GitHub and then cloning to make a change is the
obvious path, and it is the one that stops.

## How a skill works

This repository publishes one plugin, and `plugin/` is it — the whole of what you
receive, and nothing else in the repo reaches you. Inside it,
`.claude-plugin/plugin.json` is the manifest, each skill is a `SKILL.md` under
`skills/`, and every bundled executable lives in one `bin/`, which Claude Code
puts on the Bash tool's `PATH`. Claude auto-invokes a skill based on its
`description`, or you can call it explicitly as `/lunar:<name>`.

All external access — HyperDX, Langfuse, GitHub — goes through the bundled
scripts, never raw `curl` or `gh api`. That is deliberate: the scripts read
`.agent.env` and route to the right API.

They are invoked by bare name — `hdx_query.sh --query ...`, not a path — which is
why the allowlist can approve them as `Bash(hdx_query.sh:*)`. That rule is
stable: it does not break when the plugin updates to a new version directory, and
it is the only spelling that works, since a path-qualified call prompts even
though the script is pre-approved.

## License

MIT — see [LICENSE](LICENSE).
