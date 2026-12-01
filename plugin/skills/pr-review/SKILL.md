---
name: pr-review
description: Use this skill when asked to review PR comments, address CoPilot feedback, respond to pull request review threads, or resolve PR conversations. Triggers on phrases like "review the PR comments", "address CoPilot feedback", "fix the PR", "go through PR comments", or any mention of pull request review threads needing attention. Always use this skill when a PR number or URL is mentioned alongside a request to review or respond to comments.
---

# PR Review Skill

Reviews all open PR comment threads one at a time. For each comment, Claude proposes its verdict and reasoning, waits for your approval, then replies and resolves.

## Bundled Scripts

All GitHub API interactions go through these scripts — never call `gh api` directly or use shell redirects:

- `pr_review_parse_comments.sh <owner/repo> <pr_number>` — list all unresolved threads
- `pr_review_parse_comments.sh <owner/repo> <pr_number> <index>` — full detail by 1-based index including replies
- `pr_review_parse_comments.sh <owner/repo> <pr_number> --id <comment_id>` — full detail by comment database ID
- `pr_review_post_reply.sh <owner/repo> <pr_number> <comment_id> "<reply text>"` — posts a reply to a comment thread
- `pr_review_resolve_thread.sh <thread_node_id>` — resolves a review thread by its GraphQL node ID

They ship in the plugin's `bin/` directory, which is on the Bash tool's `PATH`
whenever the plugin is installed. **Invoke each by bare name** — never by an
absolute path. A path-qualified call prompts even though the script is
pre-approved, because the permission rules match the bare form. The `pr_review_` prefix is
deliberate: these rules approve a command *name*, so a generic one like
`post_reply` could be satisfied by an unrelated executable earlier on `PATH`.

The matching rules live in the toolkit's `install/user/settings.json` template
and **nothing applies them unasked** — a plugin cannot ship a permissions layer.
`lunar_install.sh` merges them when the user asks, and `/lunar:setup` drives it.
If every call prompts, that is unfinished setup, not a broken skill. Say so once,
name the fix, and continue; it is never a reason to fall back to `gh api`
directly.

Two failures are environment rather than defects: `Missing required command: gh`
(exit 127) means the GitHub CLI is absent or unauthenticated — tell the user to
install it and run `gh auth login`; and `command not found` on one of these
scripts means the plugin's `bin/` is not on `PATH`, so the plugin is disabled or
the session predates the install. Neither is a reason to edit a script.

Each script is invoked independently — never chain them.

## Inputs

- **`$PR`** — PR number (e.g. `123`)
  - If not provided, ask: *"Which PR number should I review?"*

## Workflow

### Step 1 — Detect Repo and Fetch Comments

First, detect the repo — never guess or hardcode it:

```bash
gh repo view --json nameWithOwner --jq '.nameWithOwner'
```

Store the result as `$REPO`. Then fetch PR details and comments:

```bash
gh pr view $PR --json number,title,headRefName,baseRefName

pr_review_parse_comments.sh $REPO $PR

# To get full detail on a specific comment (e.g. comment 6):
pr_review_parse_comments.sh $REPO $PR 6
```

Collect every top-level comment, noting for each:
- Comment ID (numeric, for posting replies)
- Node ID (for resolving threads)
- File and line
- Full comment body

Then read the review bodies, which are not threads and are not listed above:

```bash
gh pr view $PR --json reviews --jq '.reviews[] | "--- \(.author.login) [\(.state)] \(.submittedAt)\n\(.body)"'
```

**A review body carries findings no thread can hold.** An inline comment can only
anchor to a file the reviewer is allowed to comment on, and GitHub's default
exclusions for Copilot code review include `**/bin/**/*`. For a repository whose
code sits in such a path, the overview body is the *only* place its findings
appear — and that includes the headline sentence above the issue list, which
names defects that are not in the list.

**A body finding is not automatically a new finding.** Each issue the body lists
links to its thread when one exists, as `…#discussion_r<comment_id>`. Take that
ID and classify the finding before queueing anything:

```bash
# For each discussion_r<id> the body links to:
pr_review_parse_comments.sh $REPO $PR --id <comment_id>
```

- **Already in the unresolved list** — it is the same finding. Triage it once,
  through its thread.
- **`--id` resolves it, but it was not in the unresolved list** — the thread
  exists and is already resolved; the lookup says so. Leave it alone. Do not
  re-queue it and do not answer it out of band.
- **No link, or the ID resolves to nothing** — genuinely unanchored. This is
  where the headline sentence's findings land, and the only case that counts
  toward the unanchored total.

**The body opens with a verdict and a headline sentence.** The verdicts seen so
far are `🟢 Approval recommended`, `🟡 Changes recommended` and `🔵 Needs a
closer look`. Show the user both as they stand. Act on the headline, not the
verdict: a `🔵` verdict has come with a headline naming a defect and with one
asking for a check by hand, and the two are handled differently below.

Three bodies mean something specific:

- *"Copilot wasn't able to review any files in this pull request"* — nothing was
  reviewed. Report that as an absent review, never as a clean one. One
  non-excluded file in the diff is enough to get a real review of the rest.
- *"No open issues"* beside a headline describing a defect — the headline covers
  issues from earlier pushes too. Check whether each one is still true at the
  head rather than assuming the list is complete.
- *"No open issues"* beside a headline asking for a check by hand, such as
  *"human verification remains necessary"*. The case above says something in
  the change is wrong; this one says something has not been checked. It is not
  a finding, since no code change settles it and no reply answers it. Nor is it
  a clean review. Quote it to the user as a check someone still has to run,
  leave it out of Step 2, and list it in Step 3. `/lunar:qa-plan` is where a
  check like this gets steps and evidence.

**Read every `<details>` block in the body, not only the open one.** The body is
collapsed sections and findings live in more than one of them:

- **`Open (N)`** — the current findings, each linking to its thread where it has
  one.
- **`Previously missed (N)`** — findings in code that has not changed since the
  last review. These usually have no thread at all, so they are unanchored and
  no count includes them.
- **`Resolved since last review (N)`** — already addressed. Do not re-queue
  these.

**The counts are not a floor.** A body has been seen reading `Findings: None`
with no `Open` block at all, beside a `Previously missed (2)` block holding two
real defects — every numeric signal said zero and the thread list agreed. So
"nothing to review" is a conclusion you reach by having read the whole body, and
never one you read off a count.

Do not evaluate or act on any comment yet. Tell the user:
**"Found N unresolved threads and M findings with no thread of their own on PR #$PR in $REPO. I'll go through them one at a time for your approval."**

In the same message, give the latest verdict and its headline, and quote every
check by hand that any body asks for. Say that each needs someone to run it, so
it is not among the items to go through.

---

### Step 2 — Process Comments One at a Time

For each thread, repeat this loop:

#### 2a — Present the Comment

Show the user:

```
── Comment N of N ──────────────────────────────
File:     path/to/file.ts:42
Reviewed: ffdc0f4 (head is 56fcbb4), outdated: yes
Comment:  <full comment text>

My verdict: ✅ Fix / ⚠️ Partial fix / ❌ No fix

Reason: <one or two sentences explaining why>

Proposed reply: (must not open with "Good catch", "Great point", "Real bug", or similar — start with the substance)
"<exact text Claude will post to the thread>"

Proposed code change: (if any)
<diff or description of change>
```

**A thread that is not on the head describes code that may no longer exist.**
`pr_review_parse_comments.sh` prints the commit each thread was reviewed against
and whether GitHub still anchors it to live code. When `Reviewed at` is not the
head, or `Outdated` is `yes`, read the file at the head *before* deciding.

The line number is GitHub's **current** anchor, remapped as the diff moves, so
it stays correct for a thread from an earlier commit that is still anchored.
Only when GitHub can no longer map the comment does the output fall back to the
reviewed commit's line, and it says so: `path/to/file.ts:42 (line at the
reviewed commit)`. That number is where the code *was*, so find the content by
reading the file rather than trusting the line.

A finding the later commits already fixed is ❌ No fix, and the reply is one
line: `Fixed in <sha>.` Do not propose the change a second time and do not
restate the original defect. This is not a rare case: on a spec PR with five
pushes, three of Copilot's four threads described problems the later pushes had
already fixed.

**STOP. Do not post the reply, make any code changes, or resolve the thread yet.**

Ask: **"Approve? (yes / edit / skip)"**

#### 2b — Wait for User Response

- **"yes" / "approve" / "looks good"** → proceed to 2c
- **"edit"** or the user provides a revised reason/reply → update the proposed reply as directed, show it again, wait for approval again
- **"skip"** → leave the thread untouched, move to the next comment

**STOP. Do not proceed until one of the above responses is received.**

#### 2c — Execute (only after approval)

Run these as **separate, sequential bash tool calls**. Never combine them with `&&`, `;`, or any other operator — each must be its own invocation so the result is visible before the next runs:

1. Post the approved reply:

```bash
pr_review_post_reply.sh $REPO $PR $COMMENT_ID "<approved reply text>"
```

Wait for it to return. Then:

2. Apply any code changes

3. Resolve the thread:

```bash
pr_review_resolve_thread.sh $THREAD_NODE_ID
```

Confirm: **"Done — thread resolved. Moving to next comment."**

Combining any of these into a single command is a violation of this skill, even after approval.

**For a finding Step 1 classified as unanchored, there is no thread.** No comment
ID exists to reply to and no node ID exists to resolve, so
`pr_review_post_reply.sh` and `pr_review_resolve_thread.sh` do not apply. A body
finding that *did* match a thread is not this case — reply and resolve through
the thread as above. For a genuinely unanchored one, post the approved reply as a
PR comment instead:

```bash
gh pr comment $PR --body "<approved reply text>"
```

That write is not pre-approved and will prompt — correct, because nothing in the
allowlist covers it. Apply the code change as usual, and record the finding as
answered in Step 3 rather than resolved, since there is nothing to resolve.

Then loop back to 2a for the next thread.

---

### Step 3 — Final Summary

```
PR #$PR Review Summary
──────────────────────────────────────────────────────
✅ Fixed (N):
  • file.ts:42 — removed unused import

⚠️ Partial fix (N):
  • utils.ts:17 — applied intent but not CoPilot's exact suggestion

❌ No fix (N):
  • config.ts:5 — intentional project constant, not a magic number

⏭️ Skipped (N):
  • auth.ts:88 — skipped at your request

📄 Answered without a thread (N):
  • lib/payments.ts — review-body finding, replied as a PR comment

🔍 Needs checking by hand (N):
  • browser rendering and slide overflow — asked for in a review body

Total threads resolved: N
```

## Rules

- ALWAYS detect `$REPO` from `gh repo view` — never hardcode or guess the org/repo
- ALWAYS read the review bodies as well as the threads, and every `<details>`
  block in them — Step 1 says which blocks hold what
- NEVER conclude a PR is clean from a count — Step 1 says why none is a floor
- NEVER report a review that asks for a check by hand as clean, and never queue
  that check as a finding — Step 1
- ALWAYS check an outdated thread, or one not on the head, against the current
  file before giving a verdict — Step 2a
- ALWAYS use the bundled scripts for all GitHub API calls — never call `gh api` directly, never use shell pipes or redirects
- To read a specific comment in full use `pr_review_parse_comments.sh $REPO $PR <index>` or `pr_review_parse_comments.sh $REPO $PR --id <comment_id>` — NEVER call `gh api` directly to look up a comment body, NEVER pipe or grep the output of pr_review_parse_comments.sh
- Never post a reply, make a code change, or resolve a thread without explicit user approval
- Always comment before resolving — never silently close a thread
- Never fix things Claude disagrees with just to clear the queue
- One commit at the end covering all changes, not one per comment
- If a thread is skipped, leave it completely untouched
- Reply text must never open with sycophantic acknowledgments ("Good catch", "Great point", "Real bug", "Nice find", "You're right", "Thanks for catching", etc.). Start the reply with the substantive response directly.
