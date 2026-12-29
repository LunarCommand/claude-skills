# Changelog

The repository ships as a single plugin, `lunar`, with one version. Each release
section is one version of it, with entries grouped by the skill they affect.

Sections at `v0.12.0` and below predate the consolidation, when every skill was
its own plugin with its own version. Those headings name the plugin and the
version it actually shipped as, and are left as they were — the record of what
users received.

**The version bump is what ships.** Anyone installed from GitHub receives an
update only when `version` changes — see [docs/RELEASING.md](docs/RELEASING.md).

This project follows [Keep a Changelog](https://keepachangelog.com/) loosely and
[Semantic Versioning](https://semver.org/).

## Unreleased

### gh-tasks

- **A task can be renamed.** `gh_tasks_update.sh --title` renames the issue.
  Before, a changed title meant handing the user a `gh issue edit` command to
  run. The skill proposes the new title with a note saying why, and waits, as it
  does for a new task's title. The issue's timeline keeps the old title but not
  the reason, so a rename with no note still goes through, with a warning.
  (#75)
- **A task can be put in a milestone.** `gh_tasks_update.sh --milestone`
  matches the repository's milestones exactly and then ignoring case, the way
  field values are matched, and `--milestone none` clears it. GitHub allows two
  milestones whose titles differ only in case, so a name that matches both is
  refused rather than guessed. An unknown name lists the open milestones, a
  closed milestone is set with a warning, and a repository that has a milestone
  named "none" has `--milestone none` refused as ambiguous. The milestone is
  settled before anything is written. (#80)
- **A task shows its milestone.** `gh_tasks_show.sh` reports `milestone`, the
  issue's own, as a title or null, beside its labels and assignees. Before, the
  milestone appeared only as a board's Milestone field, so a reader had to know
  to look there, and an issue on no board showed none. (#89)
- **A single-select field can take a new option.** `gh_tasks_field.sh --field
  "Release" --add-option "next release"` adds one, with `--color` and
  `--description` when wanted. Before, a value the board did not have stopped
  the work until someone added it by hand in the board's settings; the refusal
  from `gh_tasks_add.sh` and `gh_tasks_update.sh` now ends with the command that
  adds it, quoted and aimed at the same board. GitHub replaces a field's whole
  option list on every change, so every existing option is sent back with its
  ID, which keeps the items that hold it, and the list GitHub returns is
  checked: an existing option that comes back missing, renamed or recoloured is
  named, and the script exits 1. When the request fails or its answer cannot be
  read, the field is read again and checked the same way, so the script says
  whether that read shows the option added and anything lost, and names any
  new option it did not add. A failed request can still be applied after that
  read, so the message says to retry with `--dry-run` first. An option the
  field already has, ignoring case, is refused, as is a name holding a control
  character, and one added to a public board needs `--public-ok`. (#86)
- **The board and a task show the issue's own status.** GitHub now keeps a
  status on each issue, separate from any board's Status field, and the two can
  disagree. `gh_tasks_board.sh` and `gh_tasks_show.sh` report it as
  `issueStatus`, with its name and category, or `null` for an issue that has
  none. GitHub marks the feature as a preview, so a read that fails while asking
  for it is made again without it, and a warning says the statuses were not
  read. (#85)
- **A task's issue status can be set.** `gh_tasks_update.sh --status "In
  progress"` sets the issue's own status, matched against the repository's
  statuses exactly and then ignoring case. The skill now treats that status as
  the task's, and the board's Status as a field like any other. A status that
  closes the issue is refused, naming the `gh_tasks_close.sh` reason that closes
  it with that status, and so is a closed issue. A public repository needs
  `--public-ok`. Only a run given `--status` reads the statuses, so other
  changes keep working if GitHub alters the preview. (#85)
- **A close reports the issue's status.** GitHub gives a closed issue the status
  matching its reason, Done, Not planned or Duplicate, so `gh_tasks_close.sh`
  already closes through the issue's status. Its output now reports that status
  before and after the close. A status that cannot be read, since statuses are a
  preview, is a warning and never a failed close. (#85)
- **A name holding a line break can no longer pass for the scripts' own data.**
  The scripts read GitHub's answers as tagged lines, with a field, option,
  label, milestone or workflow name last on its line. A line break inside such
  a name started a line of its own, which could pose as any tag, the
  repository's visibility included, and be read ahead of the real one. A line
  break in a name now reads as U+FFFD.
- **A field change on a private board no longer asks for `--public-ok`.**
  `gh_tasks_update.sh` refused every write to an issue in a public repository,
  including a change to board fields alone, which writes nothing to the issue.
  A field value is as visible as the board that holds it, so a field-only change
  is now judged by the board: it needs `--public-ok` on a public board and not
  on a private one. A note, title, milestone, issue status or parent still
  follows the repository, and so does Status on a board that can close the
  issue, below.
- **`gh_tasks_update.sh` no longer closes a task silently through Status.**
  GitHub turns on an "Auto-close issue" workflow for every new board, which
  closes an issue when its Status reaches the board's done value, about a
  second after the change. On a board where that workflow is on, or where the
  script cannot tell, a Status change on an open issue now follows the
  repository's `--public-ok` rule. It says the change can close the task, in a
  warning or ahead of a refusal, and reports a close that comes within a few
  seconds. The skill dry-runs a Status change to what may be the done value
  first and treats one that can close as a close: propose it, wait, and close
  with the note first.
- **Adding a task judges its fields by the board.** `gh_tasks_add.sh` asked for
  `--public-ok` only for a public repository, so the fields it set on a private
  repository's task on a public board became world-readable unasked. A field
  written on a public board now needs it too, whether set with `--field` or by
  the board's "Item added to project" workflow when it is on, or might be.
  Setting Status on a board whose Auto-close workflow is on, or might be, warns
  that the new task can be closed, waits a few seconds, and reports the task's
  `state`, which is null when it could not be read. A run that stops once the
  create is sent, from a failed field write or an interrupt, names the task,
  or says one may have been created, and says whether the board may still
  close it. (#88)
- **Closing a task on a public board asks for `--public-ok`.** GitHub's "Item
  closed" workflow, on by default, sets an item's Status when its issue closes,
  on every board holding the issue, so a close changed a world-readable field
  on any public one with no `--public-ok`. The close now needs it when any
  public board holding the task has that workflow on, or the script cannot
  tell, and a line ahead of the refusal names each board. A task on more
  boards than the script reads needs it too. (#88)
- **`gh_tasks_update.sh` reports an unread state as null.** After a Status
  change on a board that may close the task, a failed last read of the issue's
  state left `state` reading `OPEN` beside a warning that it was unknown. It
  now reads null.
- **A misspelled field value no longer leaves an update half done.**
  `gh_tasks_update.sh` checked each field's value just before writing it, so a
  bad value after a good one stopped with the first already written and nothing
  saying so. Every field name and value, and whether the parent exists, is now
  checked before the first write, and a date has to exist on the calendar:
  2026-06-31 is refused, by `gh_tasks_add.sh` too. When GitHub still refuses a
  write part way, or the run is interrupted, the report names what landed and
  what was being sent, which may have landed too.
- **Names holding a backslash, or shaped like a number, match themselves.**
  Field names, field values and labels were compared after awk had read
  backslash escapes in them, so a value such as `C:\temp` never matched its own
  spelling. Names shaped like numbers were compared as numbers, so `1.1`
  matched `1.10`.

## v1.6.2 — 2026-12-02

### setup

- **`lunar_doctor.sh` gives the right reason when a session predates an
  update.** Run in the same session as `/plugin marketplace update`, the doctor
  answers for the copy the session started with, so the install record names a
  newer copy than the one running. It blamed a directory marketplace for that,
  which is the reason only when a checkout is loaded. When the running copy is
  itself an installed one, it now says a session keeps the copy it started with,
  and to restart Claude Code to load the new one. The setup skill's table of
  findings tells the two cases apart the same way.

### Repository

- **The README says the marketplace refresh is the whole update.** It installs
  the new version with no separate offer to accept, and `lunar_doctor.sh` shows
  that version once Claude Code restarts. `docs/RELEASING.md` checks a release
  the same way.

## v1.6.1 — 2026-12-01

### pr-review

- **A review that asks for a check by hand no longer reads as clean.** Copilot's
  review body opens with a verdict and a headline sentence. Under `🔵 Needs a
  closer look` with "No open issues", the headline can ask for something to be
  checked by hand, such as how a page renders in a browser, rather than name a
  defect. The skill's rules covered only a headline naming a defect, so nothing
  said what to do with this one: it could be reported as a clean review, or
  treated as a finding to fix and answer. The skill now shows the verdict and
  headline, quotes the check as one someone still has to run, and lists it in
  the summary under its own heading, with no fix or reply proposed. It points to
  `/lunar:qa-plan` for turning the check into one with evidence.

## v1.6.0 — 2026-11-28

### qa-plan

- **New skill: a QA plan to build, then work through, before deploying.**
  `/lunar:qa-plan` takes a built change — a PR, a branch or a release range —
  and writes `_qa/<slug>-qa.md`: the checks someone runs before deploying it,
  manual ones included. Each says what to do, whether an agent or a human can
  run it, what counts as evidence that it passed, and the risk if nobody checks
  it, and carries a result line that starts as `not run`. A PR is pinned by its
  head commit, so one from a fork works too, and a commit your clone lacks is
  fetched only once you agree. Building the plan runs nothing.

  Before going further it confirms scope in at most four questions: the target,
  which kinds of check to look for, the acceptance criteria when no feature plan
  states them, and where you can actually verify. It then looks at the change
  once per kind of check — does it work, edge cases, failure modes, regression,
  and the deploy itself when the change carries config or a migration — and
  asks you about anything the repository does not say before it writes the
  file. Every acceptance criterion gets at least one check, and one that none
  covers says so. A lens that was left out shows as `not assessed` in the
  coverage matrix, and one that looked and found nothing as `none proposed`,
  never as an empty cell.

  Running the plan, in the same session or a later one, reads it and the change,
  says which checks the agent can do and which need you, and waits for you to
  agree. The agent then does its share, recording each command and its output on
  the check's result line, and walks you through yours one at a time, with the
  commands or a script under `_qa/<slug>/` and what you should see. Where one of
  its checks needs one of yours done first, it walks you through that one first.
  When your checkout is not at the plan's commit, or has uncommitted edits, checks
  that run your code use a throwaway checkout with an environment built from it.
  Any credential, token, key or personal data in the evidence is replaced with a
  marked redaction before it is written down.

  It never deploys, publishes or touches shared data unless you hand it that check
  by name, and changes nothing in the plan but the results and the status line.
  So a stopped run picks up at the first check still `not run`, and "carry on with
  the QA plan" finds the plan you were part way through. Both modes run in your
  session, with no subagents.

  `feature-planning`, `adversarial-review` and `mutation-test` each gain one line
  saying when to reach for it instead.

### Repository

- **The refutation-mandate parity check names its engines in one list**, which
  both the missing-file guard and the comparison read, so adding an engine is a
  one-line change.
- **1.5.0 installed from `main` before it was tagged lacks feature-planning's
  plan-hash fix (#64).** The fix landed without a version bump, so those installs
  were never offered it; 1.6.0 reaches them. `lunar_doctor.sh` prints the commit an
  install came from, and the tagged 1.5.0 is `476760f`.

## v1.5.0 — 2026-11-27

### adversarial-review

- **`adversarial_review_path.sh` finds an engine in any skill, not only this
  one.** It searched `adversarial-review`'s own folder, so no other skill could
  ship a workflow engine. It now searches every skill in the copy of the plugin
  that contains it, and still never another copy. A name that more than one
  skill ships is refused rather than resolved to whichever it found first, which
  also means `adversarial_review_path.sh SKILL.md` is now refused: every skill
  has one. Engine names, which is what the skill passes, resolve as before.

### feature-planning

- **Ticking off a task no longer changes the plan's recorded hash.** v1.4.0
  began recording the plan's hash when it is approved, and Step 5 ticks tasks
  off as it goes, so the first tick made an approved plan look changed to any
  later check. The hash now reads every ticked box as unticked, so it moves only
  when the plan's content does. A plan with no ticks hashes as it did before; an
  approved plan already under way needs its hash recorded once more.

### Repository

- **`validate.sh` runs the resolver instead of only checking its spelling.**
  Each bundled engine has to resolve to its own path in the checkout, and a
  path-shaped, unknown or shared name has to be refused. Copies of the script in
  throwaway trees check that it answers only for the tree it sits in. A second
  check requires engine file names to be unique across skills, since the
  resolver refuses a duplicate.

- **`validate.sh` runs `feature-planning`'s hash command.** The command lives in
  `SKILL.md` as text an agent copies, so the check pulls it out and runs it on
  small fixture plans: ticking a box in any Markdown task-list form, rewriting
  the Status line, and a blank line under the heading must leave the hash
  alone, while an edit, or a `[x]` inside a sentence, must change it. CI
  runs it on macOS too, so the command is proven on that awk as well. The
  sentences describing which checks are syntactic no longer list the
  exceptions by name, since each new one made the list wrong.

## v1.4.0 — 2026-11-26

### feature-planning

- **The analysis can be walked through instead of edited.** A requirements file
  routinely carries thirty or more items to settle, and answering them by editing
  `A:` lines is slow. Step 2a offers to put them in front of you one at a time,
  each with the recommendation the agent would act on, and writes your answers
  back into the file as they are given. The offer is made once and declining it
  changes nothing: the file route is unchanged and equally correct.

  Where the answers live has not changed, which is the point — an answer that
  exists only in the chat transcript is not recorded, and Step 3 now checks for
  exactly that. The walkthrough still does not open Gate 1; only "answered" does,
  however many items it settled.

- **Six analysis kinds now carry stable IDs.** `C-<n>` concerns, `G-<n>` gaps,
  `OPP-<n>` opportunities, `ALT-<n>` alternatives, `Q-<n>` questions, `D-<n>`
  directions — numbered within their own kind so appending a gap never renumbers a
  question, and kept when the item moves. Same reason `T-<n>` and `P<phase>.<task>`
  exist: chat and the file have to be able to name the same item.

  The kinds were never uniform, and a table in Step 2 now says so rather than
  leaving it to be inferred: which carry an ID, which carry a recommendation, which
  have an **Open** / **Addressed** split, and where an answer to each is recorded.
  Alternatives carry an ID but no per-item recommendation, because
  `### My recommendation` decides them together.

  An item the agent cannot honestly call now says so — `Your call — <what only you
  can decide>` — rather than carrying a manufactured recommendation. An invented
  one reads exactly like a real one, and it does the most damage on the items the
  agent understands least. Such an item is left in the file rather than forced into
  a multiple choice: the dialog has no one-option form, and inventing a second
  choice to fill it is how a `Your call` item would acquire a recommendation nobody
  made.

- **The templates say which of their lines are for you.** The plan template was one
  163-line block with two audiences in it: the shape of the file the agent writes,
  and instructions for filling it in. Seven of those instructions referenced steps
  and gates of the skill itself, which the file's reader has no access to, so the
  agent either copied them into the artifact or decided line by line which to keep.
  The Approach Analysis template had the same defect in three places — and that one
  is appended to a file the user reads and edits, where an instruction written about
  the user in the third person is harder to miss.

  Three markers now carry the whole rule, stated once at Step 2 and pointed at from
  Step 4: an italic parenthetical is an instruction and is never copied, angle
  brackets are a placeholder to replace, anything else is the file's own text. IDs
  are the one thing that looks like a sample and is not — `C-1`, `G-1`, `T-1`,
  `INV-1` and `P1.1` are the real first values, so they carry no brackets.

  The instructions stay beside the sections they govern rather than moving to a list
  above each template: a note about Non-Functional Requirements is worth more next
  to that heading than in a preamble to a 177-line block. Two sections needed more
  than a marker. `## Status` holds `Drafted` alone now, with the later states and
  the transitions that produce them in a note beneath. The Amendments block had
  angle brackets holding instructions rather than content, so its `Supersedes` and
  `Adds` lines now carry real placeholders and the rules for updating Test
  Definitions, `## Coverage` and the baseline sha sit in a note of their own.

- **Accepting a plan and approving it later no longer always reports a change.**
  Gate 2 recorded the baseline as the hash of the whole plan file, its `Drafted`
  line included, while the re-entry check and an amendment hash the plan with
  its Status line removed. The two could never match, so a plan accepted and
  approved later was always reported as changed and sent back through Gate 2.
  All three now compute the same hash, and Gate 2 gives the command.

- **"approved" now records itself.** It used to leave `## Status` at `Drafted`
  for the whole implementation, which routinely spans sessions, so a later
  session could not tell the plan had been approved, and an amendment made
  during the build had no baseline to supersede. It now writes
  `Approved — in progress` with a date and the plan's hash, the same way
  "accepted" does.

- **Decisions made while writing the plan are marked.** Gate 1 settles what you
  were asked, and writing the plan settles more, but those choices sat unmarked
  among your answers. `## Clarifications & Decisions` now tags them
  `Decided while planning:`, and the Gate 2 message names each one, since they
  are the part of the plan nobody has reviewed.

- **An empty Addressed or Direction section reads `None yet.`** Their templates
  held an instruction in angle brackets, which the markers define as a
  placeholder to replace, and nothing said what an empty one should hold, so
  each run made up its own. The instructions are notes now, and an empty list
  reads `None yet.`, distinct from `None open.` on a list with nothing left
  open.

### Repository

- **The recommended workflow fixes what it notices.** Step 2 said to list adjacent
  issues for later and not fix them, which left the handoff carrying a list of
  small things that should simply have been done. Inside the planned scope a real
  defect is now fixed by default and the handoff reports it as fixed. Four things
  are still reported rather than fixed: anything that changes a plan decision,
  anything needing a product or domain call, anything outside the scope step 1
  named, and anything whose fix needs an entry on the never-without-ack list.

  That list is unchanged, and it is what bounds this. A cleanup nobody asked for is
  still a cleanup rather than a defect.

  **A review's findings are not things you noticed.** Step 7 still says report every
  finding with its disposition and wait, because a review hands back a batch of
  conclusions and authorizing the review was never authorizing the fixes. Both rules
  now say where the line between them falls rather than leaving it to be inferred,
  since read alone each one reads as contradicting the other.

- **The handoff's one `Noticed but didn't fix` bucket becomes three** — what was
  fixed along the way, what was noticed and left with the reason it was left, and
  what needs the user: a decision, a call only they can make, or anything the agent
  could not do alone. One bucket could not distinguish something already handled
  from something waiting on someone, which is the distinction the list exists to
  carry. Empty buckets are omitted, as before.

## v1.3.1 — 2026-11-23

### setup

- The skill now says what to do when a permission classifier **blocks**
  `lunar_install.sh --apply` rather than the script refusing. One does, naming
  it as undermining oversight — which is the same judgement that keeps the
  script off the allowlist, so it is the control working rather than a fault.
  The agent is told to hand the command to the user and, explicitly, never to
  write `~/.claude/settings.json` with the Edit tool or a redirect instead: that
  is the same change with the verification, the backup, the collision report and
  the prompt removed. Found on the first run against a real settings file, where
  the agent improvised the right answer with nothing in the skill to guide it.

- The refusal table's description of itself said it covered four entries while
  the table held six. Both counts are gone rather than corrected — the figure
  had gone stale once per row added, which is what this repo's rule about
  figures that date describes.

### Repository

- The README's instruction for running the installer yourself offered a bare
  command in a terminal. `plugin/bin` is on the Bash tool's `PATH` and not a
  login shell's, so that spelling fails with `command not found` — which this
  toolkit's own skills teach as "the plugin is not loaded", making the fallback
  a false diagnosis handed to someone already troubleshooting. It now gives the
  `!` form, and points at the absolute path `lunar_doctor.sh` prints for anyone
  who wants a real terminal.

## v1.3.0 — 2026-11-22

The version moved to 1.3.0 on 2026-11-21, ahead of this tag, and the payload
under it changed twice afterwards: `lunar_doctor.sh` on the 21st, then
`lunar_install.sh` and its fixes on the 22nd. An install taken from `main` in
between therefore reports 1.3.0 while holding less than this section describes.
The version string does not identify a payload here — the install record's
`gitCommitSha` does, and "Verifying a release reached users" in
`docs/RELEASING.md` says how to resolve one against the repository.

### setup (new)

- A new skill that answers whether the toolkit is installed and configured, and
  turns what it cannot explain into a filable issue. `lunar_doctor.sh` reports
  the loaded plugin copy and its version, the install record, your permission
  rules against the shipped template, the user CLAUDE.md, the current project's
  `.agent.env`, and every command the skills shell out to.

  It counts permission rules rather than matching a pattern, because a template
  merged at an older version is worse than one never merged: the read-only half
  of a skill works and the write half prompts, which reads as the skill
  misbehaving. It also reports a rule sitting in two buckets — precedence is
  `deny > ask > allow`, so the stricter silently wins and the file does not show
  it — and refuses to pick one for you.

  **It does not refuse when a dependency is missing**, which every other script
  here does. A diagnostic that exits 127 because `python3` is absent has refused
  to answer at the moment it was most needed, so each absence is a finding and
  the run continues. It is read-only and exits 0 whenever it ran: the findings
  are the result, not the exit code.

  **Output is redacted by default** — `$HOME` prints as `~`, `.agent.env` is
  reported by key name with no values, permission rules are read as strings —
  so it can be pasted into a public issue. `--raw` turns that off for reading it
  yourself.

  The user CLAUDE.md is checked by **section heading, not content**. That file
  exists to be edited, so a diff would warn forever and mean nothing; a heading
  the template carries and the file does not is the case worth reporting,
  because it is what a copy merged from an older version looks like — the whole
  section absent rather than a stale sentence inside one.

  A script that ships without a permission rule on purpose says so in its own
  header, as `# lunar:unruled <why>`. `scripts/validate.sh` and the report read
  the same marker, so they cannot disagree about which absence is deliberate.
  Two scripts carry it: `mutation_test_worktree.sh`, whose rule would approve a
  `bash -c` wrapper rather than its payload, and `lunar_install.sh`, whose rule
  would sit in the file it writes.

- `lunar_install.sh` merges the permission template into
  `~/.claude/settings.json`, which is the half `lunar_doctor.sh` could only
  report on. **The default writes nothing** — it prints the rules it would add
  and a diff — and `--apply` is what commits it. That is the opposite of the
  `gh_tasks_` scripts' `--dry-run`, deliberately: a mis-closed task can be
  reopened, where a mangled settings file can withdraw the agent's ability to
  fix it. The default exits 1, because the status describes the file rather
  than the run — after a report the file still does not hold every template
  rule. A report exits 0 when there is nothing left to add.

  It edits as text and verifies as JSON. Rules are inserted textually so the
  file keeps the formatting and grouping its author gave it, since a serialiser
  drops the blank lines that make a long list navigable. Text editing can land
  in the wrong place, so the result is parsed and compared against the
  original — every key outside `permissions` identical, every list equal to its
  old contents plus exactly the planned additions — and anything else writes
  nothing. Only `permissions` is touched, and only by adding.

  **It prompts on every call and will keep doing so.** It ships
  `# lunar:unruled`, because a rule approving it would live in the file it
  writes: the toolkit pre-approving the script that grants the toolkit its
  permissions. The prompt shows whether `--apply` was passed.

  Things it hands back rather than deciding, each named on stderr with exit 3:
  a rule the template wants in one list while your file has it in another
  (precedence is `deny > ask > allow`, so adding it beside yours would hand the
  stricter list the decision without the file showing it), an inline array, a
  file written on one line, and a file that changed while it was running. The
  two shape refusals print the rules to paste; a collision does not, because
  the placement is yours and there is nothing to paste. A collision where the
  template **denies** what your file permits is called out separately rather
  than in the same neutral wording — that direction drops a protection instead
  of adding one.

  **A symlinked settings file is followed, not replaced.**
  `~/.claude/settings.json` is commonly a link into a dotfiles repo, and
  renaming onto the link would swap it for a regular file — leaving the real
  file without the rules and the repo showing no change. The file the link
  points at is what changes; the backup stays beside the link, since the file it
  points at is usually in a version-controlled dotfiles repo and already has a
  history. Both the backup and the replacement are created at the mode of the
  file they came from, rather than at whatever the umask gives.

  The file is read before the plan is built and checked again before anything is
  written, so an edit landing in between is refused rather than silently
  overwritten. That narrows the window; closing it would mean locking a file
  nothing else locks.

  **The diff prints only the lines it adds**, never surrounding context. The
  keys next to `permissions` in a real settings file are `env` and
  `apiKeyHelper`, so printed with context the report put live API keys into the
  agent transcript on every run — the egress the template denies `Bash(env)` to
  prevent. What remains is a slice of your own permission rules, so it still
  belongs in a terminal rather than in an issue; `lunar_doctor.sh` is the one
  whose output is redacted.

  A file written with CRLF keeps its line endings, and the backup is a
  byte-for-byte copy of what was there.

### Repository

- `scripts/install-acceptance.sh` is a second behavioural suite, for
  `lunar_install.sh`, and `scripts/validate.sh` runs it. It covers each file
  shape the merge edits and each one it declines, the collision paths, the
  backup and where it lands, a symlinked settings file, the mode both new files
  are created at, line endings, and every exit status the script documents. The
  suite prints its own assertion total, which is the number worth trusting. Its last four cases break the insertion on a copy of the script and
  require that nothing is written, so the verification step is held to the
  repo's rule that an assertion must be able to kill the check it names — and
  each mutation is checked for having changed the script at all, since a `sed`
  expression that quietly stops matching turns the whole block into an
  assertion that the unmutated script works.

  Every case runs against a throwaway `HOME`, so it never reads or writes the
  real `~/.claude`. `--quick` still skips both suites: a pre-commit hook earns
  its place by being fast, and a behavioural failure belongs where it gets
  investigated rather than bypassed.

- `install/user/settings.json` says to edit it as text. One pass through a JSON
  serialiser to add a single rule re-sorted the allow list, flattened every
  group in `ask`, and escaped the em-dashes in its own header comment: the blank
  lines inside those arrays are whitespace a serialiser drops, and they are what
  makes a list that long navigable. The JSON was identical and the file was no
  longer readable.

- The repository has issue templates. The bug form asks for the
  `lunar_doctor.sh` report first, because most reports of a broken skill are
  unfinished setup, and asks which copy ran — a defect in a local checkout that
  does not reproduce from a released version is a different report.

- The config templates ship **inside the plugin**, at `install/` within
  whichever copy you installed, rather than only in the repository. Nothing
  applies them and nothing reads them automatically — `plugin.json` still has no
  `permissions` field and no settings layer — but a tool running from the
  installed copy can now read them, which it could not before: outside the
  plugin root, nothing exists. The practical gain today is that merging no
  longer means fetching the file from GitHub first. Repository paths move from
  `install/` to `plugin/install/`; the paths the skills name were always meant
  as plugin-relative and are unchanged.

- `docs/RELEASING.md` says what a release section has to disclose and how to
  check that a release landed. Two gaps it had: the version can move more than
  once between tags, and each intermediate version was offered to anyone who
  updated while it sat on `main` — so it shipped untagged, and a user running it
  finds its number nowhere in the changelog. `1.1.0` did exactly that. The
  verifying section also told you how to update without saying how to confirm
  the update took; it now names the install record, a capability check, the
  resolver that says which of the two copies on disk actually loaded, and the
  one check that covers the settings you merged into `~/.claude/`, which no
  version field records. The `v1.2.0` section now discloses the 1.1.0 it covers.

## v1.2.0 — 2026-11-21

This section covers **1.1.0** as well. The version moved twice since `v1.0.1`:
1.1.0 landed on `main` on 2026-10-29 with the gh-tasks read path, and 1.2.0 two
days later with the write path. Only the second was tagged, so anyone who ran
`/plugin marketplace update` in that window was offered a 1.1.0 that has no tag
and no section of its own. The gh-tasks entry below describes both halves.

### gh-tasks (new)

- A new skill that reads a project's work queue from GitHub issues organised on
  a GitHub Project, so the queue survives the machine it was written on. Ask it
  "where are we" or "what's next" and it answers in prose; ask for one task and
  it reads that task's comments, which are where a change of mind or a reversed
  ruling actually lives. `gh_tasks_board.sh` prints the board, `gh_tasks_show.sh`
  prints one task.

  It finds the board through the link between the board and your repository, so
  most projects configure nothing. Where GitHub refuses to link them — a board
  and the code repos under different owners — `~/.claude/gh-tasks.conf` names
  it instead; `install/user/gh-tasks.conf` is the template. A row in that file
  takes precedence over a link, which is what makes it able to override a
  linked board and to declare the visibility a workspace expects.

  **It reads, adds, updates, closes and reorders**, and says plainly what it
  will not do rather than reaching for `gh` directly: reopening a closed task,
  rewriting a body, clearing a parent, multi-select fields, and moving a task to
  the bottom of the order.

  `gh_tasks_add.sh` creates a task — an issue in the destination repository,
  placed on the board in the same call, with its board fields set — and
  `gh_tasks_update.sh` changes one: its fields, a note appended as a comment,
  its parent. A task's body is never rewritten, because the body says what is
  true now and the comments are its history. Both take `--dry-run`, which
  resolves every name and value and prints what it would send without sending
  it.

  **A write into a public repository refuses unless `--public-ok` says to do
  it**, because an issue is exactly as public as the repository it lives in. The
  same refusal covers a declared visibility that disagrees with the real one, in
  either direction. Both exit 78.

  Field and value names are matched against the board's own list rather than
  spelled into a mutation, so a name the board does not have refuses and lists
  what it does have, and what gets reported back is the board's spelling of what
  landed. A field the board derives from the issue — its title, labels,
  assignees, milestone — is refused with the place the value actually lives.

  Creating validates every field, value and label before it creates anything, so
  a misspelled one refuses while there is still no issue to delete. Where a write
  does stop part way, it names what already landed instead of leaving it to be
  discovered.

  `gh_tasks_close.sh` closes a task as `completed`, `not-planned` or
  `duplicate`, and posts its note before closing so the reason is in the task's
  history rather than only in its state. A duplicate has to name what it
  duplicates. An already-closed task is refused rather than closed again, and
  there is no reopen: a close is the one write here that cannot be taken back.

  `gh_tasks_move.sh` moves a task within the board's manual order — `--top`, or
  `--after N` — which is the order the board reads as the working queue, so it
  is how a task becomes the next one. Both tasks must be on the board. It is the
  one writer with no `--public-ok`, because a position is board metadata and
  reordering publishes nothing; a visibility mismatch still refuses.

  Two things it will tell you that are easy to get wrong. An issue is exactly as
  public as the repository it lives in, whatever the board's privacy says — a
  private board hides the board, not its items. And the order items come back in
  is the board's own manual position, the one you set by dragging: it is not a
  field, cannot be sorted on, and a view with a sort applied no longer shows it.

  Needs the `project` token scope, which ordinary `gh` auth does not include.
  Without it the scripts exit 77 and print the one command that fixes it.

  Asking for closed items orders them by when they closed rather than by board
  position, because "what did we finish" is a question about dates.

  What it could not see, it says. A partial read reports how many items went
  unread; a board that changed while being paged is reported rather than passed
  off as complete; an item whose labels, assignees or sub-issues were capped
  names the capped list; a field value of a type the scripts do not decode is
  counted, so a missing field is never mistaken for an unset one; and a capped
  comment read is flagged, because an unread comment is where a reversal
  usually is. `GH_TASKS_FIELD_PAGE` raises how many fields are read per item.

  Asking for one task by number without naming its repository consults the
  board, and an issue found that way is accepted only once the board turns up
  among the issue's own projects — so an unrelated repository's issue with the
  same number is never returned as the task. Where that lookup read only part
  of the board, `boardReadComplete` says so and the match is reported as the
  one found among the items read, not as settled.

  Discovery refuses rather than guesses when a repository is linked to more
  boards than can be read at once: one open board among those read is not
  evidence it is the only one, and none among them does not mean none exists.
  Name the board in the config file in that case.

  Looking up a task by number reads the whole board rather than its first page,
  so an issue number carried by two of the board's repositories is reported as
  ambiguous instead of being answered with whichever came first.
  `GH_TASKS_LOCATE_PAGES` caps that read at 10 pages by default.

  When the board itself cannot be read, the error says where its number came
  from — a row in the config file, a repository link, or `--owner`/`--number` —
  because GitHub answers a deleted board, a wrong number and a board the token
  cannot see with the same message.

### feature-planning

- **The analysis stays current while Gate 1 is open.** Gate 1 is a
  conversation: answers arrive in chat at least as often as in the file, and the
  skill said nothing about the interval, so an analysis left as first written
  ended up with half its concerns settled and still reading as live — and Step 4
  wrote the plan against it. **Concerns & risks** and **Gaps & holes** now split
  into **Open** and **Addressed**, so settling something is a move with a reason
  attached rather than an edit that loses the question it answered. A decision
  answering no single question goes under **Direction taken at Gate 1**, which
  had nowhere to live. Step 3 verifies both. None of it opens the gate.

- **A plan that turns out wrong is amended, not edited.** Step 5 already said to
  stop and revise with the user, and said nothing about what that leaves behind.
  The superseded reasoning vanished, and the sha recorded in `## Status` no
  longer matched the file — so the Gate 2 re-entry check either fired on a
  legitimate revision or had its baseline quietly rewritten, which turns the one
  guard designed to span days into theatre. An `## Amendments` section now sits
  directly above `## Status`, omitted until first used. Each entry says what it
  supersedes and why, adds any new `T-<n>` or `INV-<n>` to Test Definitions *and*
  to `## Coverage`, and records the baseline it supersedes — the new sha lives in
  `## Status` alone, because the re-entry check strips only that line and a sha
  written into the hashed body cannot describe the body it was taken from.
  Coverage matters because
  the self-check runs once, at Gate 2, and an amendment is how its result goes
  stale.

- **`### Non-Goals` and `## Out of Scope` say which is which.** Both read as
  "what this will not do", so a planner filling both either duplicated or split
  them arbitrarily. Non-Goals is permanent and by decision; Out of Scope is
  deferred and could be the next piece of work. The test is whether revisiting it
  would be a change of mind. Out of Scope also now names where an Opportunity
  declined at Gate 1 goes.

### langfuse

- `langfuse_query.sh` run with no arguments, or with a command it does not
  recognise, answers with its usage text. The three `.agent.env` keys are
  checked once a command has been named, so asking what the script does is no
  longer answered with what has not been configured yet. When a key really is
  missing the refusal names every one of them at once, and names the
  `.agent.env` path it read — which is the one in the current directory, not a
  parent, and was the part easiest to get wrong.

### pr-review

- The skill reads a PR's review bodies as well as its comment threads. An inline
  comment can only anchor to a file the reviewer may comment on, and GitHub's
  default exclusions for Copilot code review include `**/bin/**/*` — so for a
  repository whose code sits there, the overview body is the only place its
  findings appear, headline sentence included. A thread list alone reported those
  pull requests as having nothing to review, and two real defects merged that
  way. A body finding links to its thread where it has one, so each is matched
  against the threads first — including resolved ones, which the bundled `--id`
  lookup reports as resolved — and only an unmatched finding is treated as
  unanchored, answered with a PR comment since there is nothing to reply to or
  resolve, and counted separately.

- The skill names the review-body blocks that hide findings. Copilot's body is
  collapsed `<details>` sections, and `Open (N)` is not the only one that holds
  defects: `Previously missed (N)` carries findings in code unchanged since the
  last review, which usually have no thread and so appear in no count. One
  observed body read `Findings: None` with no `Open` block beside a
  `Previously missed (2)` holding two real defects — every numeric signal said
  zero and `Unresolved: 0` agreed. The skill now reads every block and treats
  "nothing to review" as a conclusion from having read the body rather than one
  read off a count.

- `pr_review_parse_comments.sh` prints the commit each thread was reviewed
  against and whether GitHub still anchors it to live code, in all three modes:
  `Reviewed at: ffdc0f4 (head is 56fcbb4)` and `Outdated: yes`, collapsing to
  `(head)` when the thread sits on the tip. Without it a finding from an early
  push looked exactly like a current one, and the skill proposed fixing it
  again — on a spec PR with five pushes, three of Copilot's four threads
  described problems the later pushes had already fixed, and that showed only
  because one comment quoted text that no longer existed. The skill now reads
  the file at the head before giving a verdict on an outdated thread, and
  answers one already fixed there with `Fixed in <sha>.` rather than
  re-proposing the change.

  A comment's `originalCommit` is the commit it was reviewed against and
  `commit` is where GitHub currently anchors it; either can be null, so both
  have a fallback and an absent pair prints `?`. The line number is GitHub's
  current anchor and stays correct for a still-anchored thread from an earlier
  commit; the output falls back to the reviewed commit's line only when the
  comment can no longer be mapped, and marks it `(line at the reviewed commit)`
  when it does. The commit *distance* is
  deliberately not shown — it is not in the thread data and would cost a
  paginated commit list for colour, where `Outdated` plus "not the head" is what
  the verdict actually turns on.

### Repository

- The mutation-test acceptance suite keeps the stderr of its two concurrent
  runs and prints the failing one's. That assertion failed once in CI with exit
  42 — a status five different refusals share — and the suite had discarded the
  only output that said which, so a failure that does not reproduce could not be
  read after the fact either.

- `scripts/validate.sh` parses each `SKILL.md`'s frontmatter as YAML, and names
  the line and column when it will not parse. Nothing here did: an unquoted
  description containing `: ` is invalid YAML, and one shipped past the name
  check, the description check, the length check, `claude plugin validate` and
  CI — a reviewer reading the diff was the only thing that caught it, and a
  skill whose frontmatter will not parse does not load at all. The parsed
  description length is reported beside the awk measurement, which over-counts
  slightly because it joins folded lines with a space. A missing pyyaml fails
  the run rather than warning, on the same reasoning as a missing shellcheck;
  `YAML_OPTIONAL=1` skips it deliberately, and CI installs it explicitly rather
  than trusting the runner images.

- `scripts/validate.sh` fails on two non-portable idioms it used to miss: a
  `mktemp` with no template, which is a GNU default that BSD rejects outright,
  and `\|` alternation in a basic regular expression, which is a GNU extension
  that BSD reads as a literal pipe — so a filter silently stops filtering and a
  scan that finds nothing looks exactly like a clean tree. The second check
  found one in `validate.sh` itself, now fixed. Both are proven against a
  canary, so a grep lacking the feature cannot report a vacuous pass.

- `scripts/validate.sh` checks that every `gh_tasks_*` option that takes a value
  is guarded against being handed another option as that value, and that each
  script's list of its own options matches the options it actually accepts. A
  list that falls behind re-opens the swallow for the one option it omits, which
  is invisible in review. Proven against three canaries: a dropped entry, a
  spurious one, and an unguarded arm.

- `docs/RELEASING.md` says which date the `CHANGELOG` heading means. It held two
  rules that disagreed: the version bump is the release and a tag is only a
  bookmark, but the heading must be the day you tag. Those diverge whenever the
  bump lands before the tag, as `1.0.1` did. The heading dates the tag, and the
  doc now says so, says the version may have been available earlier, and says
  to re-date the heading if the tag slips — the step that was missing.

- `install/user/CLAUDE.md` matches the workflow it is a template for again. It
  had one commit, was genericized from a copy older than the live file, and was
  never re-ported: two workflow rules were missing, the code-comments section
  predated a rewrite, it still listed a `docs/` branch prefix that is no longer
  used, and it pointed the long-form at `_docs/`, which nothing uses. Merge it
  again if you took the old one.

- Two optional config templates, kept apart from the ones the skills need, so the
  line between a requirement and a preference stays visible.
  `install/user/settings.optional.json` is the rest of one
  `~/.claude/settings.json` — empty commit and PR attribution, which is the
  setting behind what `install/user/CLAUDE.md` asks for in prose, notification
  preferences, and two that cost money on the account that adopts them. It
  carries no `permissions` key and `scripts/validate.sh` asserts that, so the
  permission template stays the only file here that grants anything.
  `install/project/settings.json` is project-scope permissions: tool grants, a
  project's test and lint commands, and a `deny` block. It repeats the user
  file's `ask` and `deny` lists deliberately, because it is checked in and the
  user file is not, so on a clone where nobody merged the user file it is the
  whole policy — and it grants `Read`, `Edit` and `Write` wholesale, which is
  what makes the `deny` block load-bearing rather than belt-and-braces. Each of
  the five protected paths carries a `Read` and an `Edit` deny, which is the
  whole set that matches anything, and the two shell histories had no `Edit`
  rule until now. No general-purpose shell reader is granted; `ls`, `wc`, `du`
  and `tree` remain, leaking metadata rather than contents, and `find` is absent
  because `-delete` and `-exec` make it a write command the `Bash(rm:*)` ask
  rule would not catch. The README's "What a permission rule actually matches"
  is the one place the reasoning behind all of that is written down.

- The permission template's `ask` list covers the class rather than the subset
  these skills happen to call, going from ten rules to twenty-nine: `switch`,
  `pull`, `apply`, `am`, `rm`, `mv`, `tag`, `rebase`, `merge`, `revert`,
  `cherry-pick`, deleting, renaming and forcing a branch, `gh repo create` and
  `gh release create`. An `allow` rule has to trace to a command a shipped skill
  runs, because a grant nobody needed is a grant nobody wanted. An `ask` rule
  grants nothing, so leaving one out costs nothing right up until a broad
  `allow` rule or auto mode would have let the command through unasked — which
  is the moment it was for. Every entry traces to `install/user/CLAUDE.md`'s
  never-without-an-ack list, its Releases section, or the commands
  adversarial-review's own instructions forbid. `git switch` is the gap worth
  naming: `git checkout` was already listed, and `switch` is the same hazard in
  the newer spelling.

- `scripts/validate.sh` asserts that `install/project/settings.json` restates
  every `ask` and `deny` rule the user template holds. The project file is
  checked in where the user file is not, so on a clone where nobody merged the
  user file it is the whole policy, and drift between the two is invisible in
  either file on its own. The drift was real before the check existed: the first
  hand comparison of the two lists found `gh pr create` missing.

- The permission template gains a `deny` list, and it is the environment and
  nothing else: `env`, `printenv`, `set`, `export`, `export -p`, `declare -p`,
  `declare -x`. These scripts take their API keys from the environment —
  `.agent.env` is loaded into the script's own process, but an exported
  `LANGFUSE_SECRET_KEY` works too — so `env` prints a live key into the
  transcript, and a transcript is not somewhere a key can be withdrawn from.
  Denying `export` also makes the langfuse skill's "never export env vars
  manually" something an agent cannot quietly skip. Credential directories and
  shell histories are deliberately absent: denying a path at user scope asserts
  a filesystem policy over every repository you open and no shipped skill traces
  to one, so those stay examples in the project template.

- `rm`, `git worktree remove`, `git worktree prune`, `curl` and `wget` join the
  `ask` list. The first three rest on something worth stating once: a rule
  matches what the agent types into the Bash tool, not what an approved script
  runs inside itself. These scripts call `rm` in six places and tear down their
  own worktrees, and no rule here touches any of it; what matters is that no
  `SKILL.md` asks the agent to run either command, so the rules cost the toolkit
  nothing and cover what adversarial-review's Step 0 exists to prevent. `prune`
  is listed for the reason the worktree runner gives for never calling it — it
  is repo-wide and would deregister an unrelated worktree whose directory is
  merely unavailable. `curl` and `wget` are a trade:
  the hyperdx and langfuse skills forbid reaching past their scripts for data
  and tell the agent that doing so triggers a permission prompt, which was only
  true while nothing had widened `curl`. The cost is a prompt on the langfuse
  skill's documented fallback for fetching public docs, a path that section
  already says to prefer `WebFetch` over.

## v1.0.1 — 2026-10-13

### All skills

- The dependency preflight is defined once, in `plugin/bin/lib/require_cmd.sh`,
  and sourced by the five scripts that used to carry their own copy. Identical
  behaviour: the same message, the same exit 127, the same remediation hints.
  A script whose install is missing the helper now says so and exits 127 rather
  than dying on an undefined function.
- The two `mutation_test_` scripts keep their own preflight on purpose. Theirs
  takes a list of commands and exits **41** with a `missing-dependency` slug
  that their acceptance suite asserts by identity, so sharing would have changed
  a documented exit code for no gain. `CLAUDE.md` now states both contracts; it
  previously said every script exits 127, which was never true of those two.

### Repository

- `docs/RELEASING.md` names the clock the `CHANGELOG` date follows — the
  tagger's local timezone, not UTC. Every release so far used it, but the doc
  never said so, and an evening tag from a US timezone has already rolled over
  in UTC: a reviewer reading GitHub's clock reports the heading as a day behind
  when it is not. The verification command it gives reads the zone recorded in
  the tag rather than the reader's own.
- `validate.sh` sees inside `plugin/bin/lib/`. The portability scan enumerates
  its own file list under a comment claiming every shell artifact in the repo,
  and a subdirectory of `bin/` escaped it — verified by planting a `readlink -f`
  in the helper and watching the scan miss it, then catch it. The doc-scripts
  check needed the same widening for a different reason: it asks whether a `*.sh`
  named in the docs actually ships, and the helper does. The allowlist check was
  deliberately left alone, since it asks which scripts need a permission rule
  and a sourced helper needs none.

## v1.0.0 — 2026-10-07

The six plugins become one. Installing `lunar` gets every skill, every bundled
script is on one `PATH` entry, and the skills-directory install route is gone.
Skills are now invoked as `/lunar:<name>`.

**If you installed an individual skill from the marketplace, this breaks it.**
`hyperdx@lunar-skills` and its five siblings no longer exist as plugins, and no
version bump can offer you a plugin under a different name. Move across with:

```
/plugin marketplace update lunar-skills
/plugin install lunar@lunar-skills
```

Then uninstall the old ones. Every invocation gains a `/lunar:` prefix, which is
the other half of why this is a major version.

- **One plugin, one manifest.** `plugin/.claude-plugin/plugin.json` replaces the
  six per-skill manifests, and `marketplace.json` carries a single entry with
  `"source": "./plugin"`. Adding a skill is creating
  `plugin/skills/<name>/SKILL.md`; there is nothing to register.
- **One `bin/`.** Every bundled script moved from `skills/<name>/bin/` to a
  single `plugin/bin/`. No basename collided. The scripts are invoked exactly as
  before — bare name, no path — and the permission rules are unchanged.
- **`plugin/` is the whole of what you receive**, and nothing outside it reaches
  you. The methodology docs, the validation suite, the CI workflow and the
  templates you merge by hand all stay in the repository where they are useful,
  rather than riding along in your plugin cache. That is enforced rather than
  observed: `validate.sh` compares `plugin/` against `git ls-files` and fails on
  any untracked file inside it.

  This matters most for a local `directory` install, which is a filesystem copy
  of the plugin root — it skips `.git` and respects neither `.gitignore` nor
  `.git/info/exclude`. With the whole repository as the plugin root, a local
  scratch directory and a gitignored `.claude/` were both copied into the plugin
  cache. Nesting the payload is what stops that, and the check is what keeps the
  nesting honest.
- **The README says plainly that the two install routes cannot coexist.** It
  warned against registering the same *plugin* twice, which is the wrong level:
  the collision is on the marketplace name. Both routes register `lunar-skills`
  and there is no way to rename one, so they are mutually exclusive per machine
  rather than merely inadvisable to combine. The path this catches is a consumer
  who installs from GitHub and later clones to make a change — the obvious next
  step, and the one that stops. Found on a machine that had the GitHub
  registration; it is not reachable from one that never did.
- **The plugin carries its own `LICENSE`**, since it is redistributed on its own.
  `validate.sh` asserts it stays byte-identical to the repository's.
- **`install.sh` is gone.** It existed to copy skills into
  `~/.claude/skills/<name>/`, which was the second of two install routes and the
  source of every "which copy is loaded" problem. The remaining route is the
  marketplace, pointed either at GitHub or at a local clone via a `directory`
  source — the latter loads the working tree in place, so an edit is live after
  `/reload-plugins`, and immediately for a script.

  `/plugin install` still writes an inert snapshot under
  `~/.claude/plugins/cache/`, pinned to the commit installed from. Nothing loads
  from it, but it exists, and `adversarial_review_path.sh` is what tells you which
  copy is running — it answers for whichever copy contains it rather than
  globbing.
- **Templates moved to `install/`.** `install/user/settings.json` and
  `install/user/CLAUDE.md` are merged into `~/.claude/` once per machine;
  `install/project/.agent.env` stays per-project. Nothing installs them — a
  plugin cannot ship a permissions layer or an auto-loading CLAUDE.md.
- **`adversarial_review_path.sh` resolves against the plugin root**, one level up
  from its own `BASH_SOURCE[0]`, and still answers for the copy that contains
  it rather than globbing.
- The adversarial-review `SKILL.md` documents the step that was previously
  folklore: **copy the resolved engine into the session scratchpad and pass the
  copy** to the Workflow tool, which accepts a `scriptPath` only inside the
  working directory. The engine lives with the plugin, outside every project it
  reviews, so the copy is the mechanism rather than a workaround. Copy it fresh
  each session; never glob for it and never reuse an older copy.

### adversarial-review

- **The Step 0 snapshot no longer lands in a shared `/tmp`.** It used
  `${CLAUDE_JOB_DIR:-/tmp}/tmp`, and `CLAUDE_JOB_DIR` is not set in a normal
  session, so every review on a machine wrote its baseline to the same
  `/tmp/tmp/ar_tree_before.txt`. A second review running anywhere — another
  project, another session — overwrote it, and the Step 5 compare then judged one
  tree against another's baseline: a change reported that never happened, or
  "tree unchanged" against a baseline belonging to a different repository. The
  snapshot is the only guard for an in-place review of uncommitted work, so it
  now goes in the session's own scratchpad, which is unique by construction.
- **An edit to an already-untracked file is no longer invisible.** Step 0
  archived untracked files but Step 5 never compared them, and `git status`
  prints `?? path` identically whether or not the contents changed — so an agent
  rewriting a module you had just created produced "tree unchanged". That was the
  highest-value case rather than an edge one: brand-new files are the ones
  holding work not yet committed, which is the state the snapshot exists for.
  Both steps now record a sorted `git hash-object` manifest of the untracked
  files, compared as a fourth check. The archive stays — it is what restores the
  files; the manifest is what detects the change.
- **A missing baseline is reported as unverified rather than as damage.** `diff`
  exits non-zero when the before-file is simply absent, which read as "an agent
  mutated the tree" and sent the reader looking for damage that was never there.
  Step 5 now distinguishes the two.
- The engine copy step says to use the session scratchpad named in the
  environment, instead of an undefined `$SCRATCH`.

### All skills

- **`--help` works on every bundled script.** It was documented as working and
  did properly on two of eight. Four failed outright: `hdx_query.sh` rejected it
  as an unknown option; `adversarial_review_path.sh` read it as a bundled
  filename; `langfuse_query.sh` ignored it and walked on into environment
  validation, emitting a raw bash error about a missing key; and
  `pr_review_resolve_thread.sh` handed it to `gh` as a thread node ID, so asking
  that script for help made a live GitHub API call. The other two printed a usage
  line but exited 1, and only after the dependency preflight, so they failed two
  of the three properties below.
- Help is answered **before** the dependency preflight. Someone without `gh` or
  `curl` installed is the reader most likely to be asking what a script needs,
  and exiting 127 at them answers a different question than the one asked.
- `validate.sh` now runs each script with `--help` and `-h`, requires usage
  output and exit 0, and requires the flag to be answered before the first
  `require_cmd`. None of this was reachable by reading the scripts, which is why
  the check runs them. All three properties were confirmed by breaking each one
  and watching the check fail.

### mutation-test

Scoping, not automation. Point it at a PR or a diff and it tells you which lines
changed and gives you a checkout you cannot damage. Choosing the mutation and
judging the result stay manual, as they were.

- **`mutation_test_changed_lines.sh`** turns a PR or a diff into a shortlist:
  every added or modified line, as `path<TAB>line`, filterable by suffix.
  Deleted lines are absent — there is nothing left to mutate. Shell only, no
  `jq` and no `python3`, so it adds no dependency to a Go or Rust project.
- It treats the diff as **untrusted input**, because the author of the PR under
  review wrote it. An added line reading `++ path` renders as `+++ path` and a
  deleted one reading `-- x` renders as `--- x`, so file headers are recognised
  only between hunks, bounded by both lengths in the `@@` header — and only the
  header portion of that line is read, since the function-context text after it
  is author-controlled too. Without that, a line could be attributed to the
  wrong file, or dropped while the summary still read as a complete inventory.
- A hunk still open at the end of the input is **refused as a malformed diff**
  rather than reported with guessed line numbers.
- **`mutation_test_worktree.sh`** is what step 3 uses: a throwaway checkout at
  the ref you name, bootstrapped, with the baseline confirmed green before your
  command runs, removed afterwards. `--ref` documents the `git fetch` a PR head
  needs, and says plainly that a non-HEAD ref means the working-tree checks are
  skipped.
- `mutation_test_worktree.sh` builds a throwaway `git worktree` to mutate in, so
  the tool never writes to your source tree. Every blocker that held the first
  attempt back lived in a back-up-and-restore path, and a tree you never write to
  cannot have them.
- **There is no batch runner, and one is no longer planned.**
  `mutation_test_changed_lines.sh` tells you which lines changed and
  `mutation_test_worktree.sh` gives you somewhere safe to mutate them; choosing
  the mutation and judging the result stay yours. A runner that did the sweep was
  written and withdrawn after five review rounds found blockers in it — every one
  in the mutate-and-restore path, and each fix opened another.
  [#13](https://github.com/LunarCommand/claude-skills/issues/13), which tracked
  rebuilding it around a worktree, is closed: its premise was that a worktree
  removes the need to restore, and that is wrong, because one worktree serves
  many mutants and each still has to be undone.
- The manual path gains the rule that makes its backup discipline
  load-bearing: mutate the file in place, never a copy in a worktree or a
  scratch checkout. An editable install records an absolute path to the original
  source, so a mutation made elsewhere is never imported, every mutant passes,
  and the run reads as missing coverage rather than as a tool that did nothing.
  Reported from a real run where the worktree shortcut looked like the tidier
  option.
- **There is no `destroy` subcommand, and no way to hand this tool a path to
  delete.** Two designs had one, and both deleted a repository — `.git` and
  uncommitted work — while printing "removed" with exit 0. The first never
  asked whether the path was a worktree; the second asked three times, printed
  git's refusal, and deleted anyway because the status was captured and never
  tested. `run` now owns the worktree from creation to teardown and its path
  never crosses the boundary.
- **It no longer claims to prove that your test command can see a mutation**,
  because nothing exit-code-shaped can. Three designs tried: break the file's
  syntax, empty it, append a statement that is fatal when executed. Each was
  defeated by a step that reads the file without running it — a linter, a type
  checker, a formatter — and in Go, Rust or Java there is no legal top-level
  fatal statement to append at all. A fourth probe would have been a fourth
  confoundable signal, not a stronger proof.
- What it establishes instead is only what it directly observes: the working
  tree has no uncommitted changes, the bootstrap you named ran, and your test
  command exits 0 in the checkout. A command that could not RUN (not found, not
  executable, killed by a signal) is reported as breakage rather than as your
  code being red.
- The wiring question moves to where it can be answered honestly — the results.
  Mutate several independent lines, and if every mutant survives, suspect the
  environment. That cannot be fooled by a linter and costs nothing.
- The uncommitted-changes check now reports untracked files too. With them
  suppressed, a test you had just written and not yet `git add`ed passed the
  check and was simply absent from the checkout — so the baseline was green,
  every mutant survived, and it read as missing coverage. That is this skill's
  most common starting state. A file carrying `assume-unchanged` or
  `skip-worktree` is refused for the same reason: it is invisible to
  `git status`, so nothing could tell whether it differed.
- `--ref HEAD` no longer buys a bypass of that check. It names the very commit
  the check compares against, and the refusal message used to steer callers
  straight to it. An explicit `--ref` to any *other* commit still skips it.
- A signal during your command now stops the run. The command was executed in
  the foreground, and bash defers trap handling until a foreground command
  returns, so `SIGTERM` did nothing until it finished — and a supervisor
  escalating to `SIGKILL` left the worktree and its registration behind with no
  message.
- The uncommitted-changes check covers the whole tree rather than one file. It
  previously checked only the file about to be mutated, so a dirty *test* file —
  the normal state when this skill is used — was silently judged at its
  committed version.

### Repository

- The three hygiene scans ask git what can be committed rather than walking the
  filesystem. They reported a personal path from a directory excluded via
  `.git/info/exclude`, which can never reach anyone; any local scratch directory
  did the same, and only locally, since CI clones fresh. They are also stricter
  in one direction now — a file someone gitignored and then force-added is
  tracked, so it is scanned.
- `scripts/validate.sh` checks that every refusal the mutation-test worktree
  script can print is asserted in its acceptance suite, and that no two guards
  share a refusal identity. Three review rounds each found a guard that could
  be deleted with the suite still green, and twice the cause was two guards
  sharing one slug so no assertion could tell them apart. The first version of
  this check had the same blind spot it was written to close — it compared sets
  of *names*, so three ref guards sharing one slug still passed it — and now
  compares **call sites**: a slug used twice fails. It checks all four
  directions, including a slug the suite asserts that the script no longer
  prints, which is what catches a guard deleted outright. Slugs no fixture can
  reach are listed with the reason, so an exemption cannot hide anywhere else.
- The settings template approves the read-only git commands the review engines
  actually mandate: `git ls-tree`, `git merge-base`, and `git branch -a
  --contains`. The absence-search and tip-recheck rules added in 0.11.0 tell
  every verifier to run these, and every one of them prompted — dozens of times
  in a single review, since the tip-recheck runs per finding per verifier. The
  template is meant to cover exactly what the shipped skills run, and for three
  releases it did not.
- `CLAUDE.md` states where `bin/` lands on `PATH`: at the end, after `/usr/bin`
  and everything else. The bare-name rule already required distinctive basenames,
  but framed a collision as a question of which copy gets reached. The order
  makes it one-sided — a same-named executable anywhere earlier shadows the
  shipped script outright, the permission rule keeps approving the call, and the
  failure reads as the skill misbehaving.
- The README no longer tells you that `plugin/bin/` is the directory on the Bash
  tool's `PATH`. That is the repository's spelling of it. Installed from GitHub
  you receive the plugin root's *contents*, so the directory is
  `<cache>/<version>/bin/` with no `plugin/` level. The old wording was true only
  of a local `directory` install, which is how this repo is developed — so it was
  the one setup that could never contradict it.
- `scripts/validate.sh` follows the consolidation. It validates one plugin
  manifest instead of six, runs `claude plugin validate` once, and checks the
  version bump against the single `version`, scoped to `plugin/` — everything
  you receive, not only the parts that execute. Two checks changed shape rather
  than moving: "every skill is listed in the marketplace" became "every tracked
  `SKILL.md` sits inside the plugin root, where it can actually load", since
  there is no longer a list to fall out of; and the duplicate-basename check is
  gone because one `bin/` makes the collision it guarded impossible. The
  end-to-end `install.sh` run is gone with the installer, which leaves
  `--quick` skipping one slow section rather than two.

## v0.12.0 — 2026-08-23

### Repository

- `CLAUDE.md` records what the checks cannot do. Every check in
  `scripts/validate.sh` is syntactic — shellcheck, the portability scan,
  `bash -n`, the manifest and allowlist agreement — so a green run says the
  artifacts are spelled correctly and nothing about whether they do what they
  claim. The defect that prompted this passed all of them: `tr '/' '_'` is valid
  shell, and also not injective, which let one file's backup overwrite another's.
  Anything that writes to a user's tree needs its backup-and-restore path read by
  hand, and external code needs reviewing when it arrives rather than after three
  fixes are built on it.

### mutation-test — 0.9.0

New skill: proves a test actually checks something, by breaking the behaviour it
claims to cover and confirming it goes red.

- It supersedes an unreleased `prove-it-fails` and takes its name from the
  technique, which is what people search for. A green run is the null result — a
  dead assertion and a live one produce identical output — so this establishes the
  one thing that discriminates.
- Restore is by file copy and verified by content. The files this skill is pointed
  at are the ones just written, so they hold uncommitted work: `git checkout` and
  `git stash` destroy it rather than restore it, and on an already-dirty file
  `git status` cannot tell a restored file from a still-mutated one.
- **Scoped runs are deliberately not in this version.** A batch runner that
  resolves a PR to changed lines and mutates them was written and then held back:
  an adversarial review found its restore path could write one file's contents
  over another — reproduced, with the run still reporting "all files restored" —
  along with a concurrency race and two paths that eval attacker-influenced
  strings. Shipping that behind a permission rule that lets it run without
  prompting would have been worse than shipping nothing. The SKILL.md says what is
  missing rather than implying a sweep happened, and
  [#13](https://github.com/LunarCommand/claude-skills/issues/13) tracks the
  rebuild — around a throwaway `git worktree` rather than mutate-and-restore, so
  the defect class cannot recur.

## v0.11.0 — 2026-08-21

### Repository

- The recommended user CLAUDE.md opens with a communication-style section: plain
  register, short sentences, no invented jargon. It states explicitly that this is
  a register and not a vocabulary limit, so the precise technical term survives —
  the failure mode of a "keep it simple" instruction is losing precision along
  with the padding.
- The two review engines are checked for drift. The Workflow runtime gives a
  script no imports, so they must duplicate their shared refutation mandates, and
  the pair has already shipped twice with documentation apologising for a rule one
  had and the other did not. Validation now asserts the four constants are
  byte-identical — and the check cannot quietly stop checking: it compares each
  constant to the next top-level statement rather than to the first blank line,
  and a missing engine file fails the run instead of skipping it.

### adversarial-review — 0.11.0

Two batches ship under one version: the code engine's verify-stage work,
and the spec engine catching up to it. adversarial-review 0.10.0 was never
tagged, so nothing was ever released under that number.

- Refutation now has to search before it accepts an absence claim. "Untested",
  "unguarded", "unhandled" are the easiest findings to state and the least often
  checked; a verifier must name the test or guard that would have to exist and go
  look for it, and "I didn't see one" is not a search.
- A finding is re-checked against the branch tip before it is reported. A PR
  reviewed mid-stream or a resumed run leaves findings that were true at the
  reviewed ref and already fixed at the tip, and reporting those as live costs the
  reader a triage pass. Only an actual fix refutes.
- Nits are judged by two verifiers instead of one, and must survive both. A single
  angle is close to no verification, and `reproduce` is skipped for this tier
  because a prose nit can never satisfy it and would be auto-refuted.
- A verifier that returns no verdict now abstains instead of counting as a
  refusal. The threshold is taken from the verifiers that actually answered, so a
  dead agent no longer deletes a finding the survivors affirmed.
- A finding no verifier judged is reported as **unverified** rather than refuted,
  in its own bucket and its own line in the run summary. A verify-phase outage
  used to render as a clean review.
- A `reviewRef` or `baseRef` that cannot safely be interpolated into a command is
  refused — a leading dash made `git diff --output <path>` reachable, and git's own
  `check-ref-format` accepts such a branch name. A refused ref is announced in the
  run log and kept distinguishable from one that was never supplied, because
  failing silently sent every agent to the pre-change default branch.
- Confirmed findings carry the panel that judged them (`asked` vs `cast`), so a
  finding confirmed by one surviving verifier is distinguishable from one
  confirmed by three, and the run warns when a finding vanishes mid-verify.
- The spec/RFC engine can review committed work in a sandbox. It accepts
  `isolate`, `reviewRef` and `baseRef` like the code engine and runs every lens,
  merge and verify agent in a throwaway worktree. Without them it could only
  review uncommitted work in the real tree — the highest-risk configuration in the
  skill — which pushed people to the code engine for spec targets just to get
  isolation, trading the right lenses for the right safety.
- Its verify stage matches the code engine's. A verifier that returns nothing now
  abstains: the engine coerced a missing verdict to `REFUTED`, so a dead agent
  voted against, and on the one-angle nit panel it used to run that killed the
  finding outright. Nits are judged by claim-true and regress, the threshold comes
  from the verifiers that answered, and a finding nobody judged is reported as
  unverified rather than refuted.
- The absence-search and tip-recheck mandates apply on the spec path too.
- Both engines warn when `isolate` is on and no `reviewRef` was passed at all. The
  refusal warning covered only a ref that was supplied and rejected, so the missing
  case ran silently while every agent read a worktree cut from the default branch —
  the configuration that has already made three verifiers refute a real blocker.

### feature-planning — 0.10.0

- Gate 2 has a second exit. `approved` means the plan is right *and* start
  building; `accepted` means the plan is right but stop here. Conflating the two
  made "good plan, not yet" expressible only by interrupting a run that had already
  started writing code.
- The plan file carries a `## Status` line through its whole lifecycle: `Drafted`
  at write time, `Accepted — not yet implemented` with a date and a plan sha at
  Gate 2, `Implemented` when the last phase goes green. The sha is what makes the
  deferred-start check answerable — re-entry compares against it and re-presents
  Gate 2 if the plan moved, rather than asserting it did not.
- Implementation tasks carry stable `P<phase>.<task>` IDs, for the same reason
  tests carry `T-<n>`: prose gets reworded, identifiers do not. Numbering within
  the phase means appending a task never renumbers another.

## v0.10.0 — 2026-08-19

### Repository

- The recommended user CLAUDE.md allows a `docs/` branch prefix. This repository
  had already used one for a documentation-only PR, so the convention and the
  practice disagreed.
- README restructured around using the toolkit rather than listing it: a contents
  list, a diagram of how the skills chain together, per-skill "use it for" entries
  with real invocations, and four sections it never had — what an adversarial
  review costs, when not to use any of this, what surprises people, and what never
  to do. The cost section is the gap that mattered: a PR-sized adversarial review
  runs 1.5-3M tokens across dozens of agents, and nothing in the repository said
  so before installing it.
- The settings template is now scoped to this toolkit. It was a personal project
  config — `defaultMode: auto`, `Write`, `Edit`, `Agent`, `Bash(make:*)`, `uv`,
  `brew`, `nvidia-smi` — that happened to contain the script rules. Every entry
  now traces to a command a shipped skill runs, which is what makes it safe to
  suggest at user scope as well as project scope, and the `README`, `CLAUDE.md`
  and `install.sh` warnings against copying it whole are gone with it.
- README documents copying a skill by hand as a third install route. The
  manifest lives in a hidden `.claude-plugin/` directory, so the obvious
  `cp -R skills/<name>/* ...` skips it, and without it the copy is an inert
  folder: `bin/` never reaches the Bash tool's `PATH` and every bare-name call
  fails. Reported downstream as the permission rules being wrong; the rules were
  correct and the manifest was missing.
- Fixed `scripts/validate.sh` on macOS. It used `mapfile`, a bash 4 builtin, and
  macOS ships bash 3.2.57 — so on a Mac the run stopped at the first check and
  everything after it was skipped. Reported by a downstream user; present since
  the script was first committed.
- The portability check no longer exempts `install.sh`, `scripts/` and
  `.githooks/`, and now covers bash 4 syntax as well as GNU-only tool flags. The
  old exemption assumed those files never left a machine we control, which a
  public repo makes false.
- CI runs on macOS as well as Linux, with the stock bash 3.2 forced onto `PATH`
  so the job cannot pass by silently using Homebrew's bash 5.
- The credential and personal-path scans filter `.git` by path rather than by
  piping through `grep -v './.git/'`, which tested the whole matched line and so
  discarded any hit whose text happened to contain that string. A committed
  `AKIA…` key on such a line was reported as clean.
- `install.sh` installs skills and nothing else. It no longer writes the
  recommended user CLAUDE.md as `~/.claude/CLAUDE.md` when none exists — that
  file now always lands as `CLAUDE.md.recommended`. An installer for skills
  should not apply a house style to every project on the machine, and the
  previous behaviour did exactly that on a fresh workstation.
- The recommended user CLAUDE.md now carries a code comment section: comment the
  why, keep it short, and keep history, dating figures and narrative out. Doc
  comments that are a public interface are explicitly exempt, and the
  pre-commit check reads the diff rather than the whole file, so it cannot ask
  for a rewrite of code the change never touched.
- Publishing a GitHub Release is now a step in the release process rather than an
  aside. A pushed tag does not create one, and a repository showing tags with no
  Releases reads as a project that does not cut them.

## v0.9.0 — 2026-08-13

First tagged release. Every plugin starts at `0.9.0`: the skills have been in
daily use for a long time, but the interfaces are still moving, so this stays
pre-1.0 rather than promising the stability a `1.x` implies.

The toolkit is now a Claude Code plugin marketplace (`lunar-skills`), so each
skill can be installed on its own with `/plugin install <name>@lunar-skills`.
Cloning and running `install.sh` still works and installs all five at once; the
two routes are alternatives, not complements.

### adversarial-review — 0.9.0

- Multi-lens adversarial review that generates findings and verifies each by
  refutation before surfacing it, with a bundled multi-agent workflow engine.
- `spec-accept-review.workflow.js` is reachable from the skill for the first
  time: Step 3b now routes between the code and spec/RFC engines.
- Workflow engines are located by a bundled resolver rather than by prose, which
  could select a stale copy when more than one copy of the skill was installed.
- Snapshot guard captures untracked files with tar's file-list mode; the previous
  `xargs` pipeline dropped all but the final batch on large working trees.

### feature-planning — 0.9.0

- Plan-before-code workflow with two human approval gates, driven from a
  requirements file or a description in chat.

### hyperdx — 0.9.0

- Query HyperDX logs and traces with Lucene syntax, against cloud or a local
  ClickHouse instance in Docker.
- Local multi-term queries no longer collapse into a single free-text term on
  macOS. The splitter used GNU-only `\xNN` sed escapes, which BSD sed emits
  literally, silently returning zero rows as if the query had succeeded.
- Transport failures (DNS, connection, TLS, timeout) report an error and a
  non-zero exit instead of an empty result with exit 0.
- `curl` is required only in cloud mode; local mode reaches ClickHouse through
  `docker exec`.

### langfuse — 0.9.0

- Inspect Langfuse traces, observations, sessions, scores, and prompts.
  Auto-detects the server's API generation and adapts to the legacy v1 REST API
  or the v4 read API.

### pr-review — 0.9.0

- Triage GitHub PR review threads one at a time, proposing a verdict for each
  before replying and resolving.
- Scripts are named `pr_review_*`. Permission rules approve a command *name*
  resolved through `PATH`, so a generic name such as `post_reply` could be
  satisfied by an unrelated executable.
- GraphQL identifiers travel as typed variables instead of being interpolated
  into the query document, and every argument is validated.
- The standalone `jq` binary is no longer required: filters run through
  `gh api --jq`, which uses the engine embedded in `gh`.
