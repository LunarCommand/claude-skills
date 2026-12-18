# Releasing

## The one thing to understand: the version bump is the release

There is no publish step. No workflow to trigger, nothing uploaded anywhere.

`/plugin marketplace add LunarCommand/claude-skills` reads this repository's
**default branch**, so the moment a change lands on `main` it is what new
installs receive. For people who *already* installed a plugin, one field decides
whether they ever get the change:

> A marketplace refresh installs an update only when the plugin's `version` in
> `plugin/.claude-plugin/plugin.json` changes.

Merge a fix without bumping that field and every existing user keeps running the
old copy indefinitely. Nothing warns them and nothing warns you — which is why
`scripts/validate.sh` fails when anything under `plugin/` changed since the last
tag but the version did not.

**A tag is a bookmark, not a shipment.** It records what shipped and lets users
pin (`/plugin marketplace add https://github.com/LunarCommand/claude-skills.git#v1.2.0`),
but tagging is not what delivers anything. The `CHANGELOG` heading dates that
bookmark and not the delivery, so it can name a later day than the day the
version became available — step 4 below says what to do about that.

## Versioning

The repository is one plugin, `lunar`, with one version. A fix to any skill moves
it, and every user gets every skill — there is nothing to install piecemeal and
nothing that can lag behind. Semantic versioning, judged from the consumer's
side:

| Bump | When |
| --- | --- |
| **major** | A user's existing invocations or config stop working: a renamed script, a removed flag, a permission rule that must change. |
| **minor** | New capability, or behaviour that changes but does not break anything already written down. |
| **patch** | A fix with no interface change. |

Prose-only edits to a `SKILL.md` still need a bump. The Markdown *is* the
artifact — a skill is its instructions — so a user running the old text is
running the old skill.

The tag matches the plugin version: `vX.Y.Z` for `lunar` `X.Y.Z`. They were
separate while six plugins shared one repository tag; with one plugin, two
numbers for one thing is a drift waiting to happen.

## Cutting a release

1. **Confirm the version is bumped.** `scripts/validate.sh` compares the
   manifest against the highest `v<number>` tag and requires a *higher* version —
   a repeat, a decrement, a missing field, or a non-`X.Y.Z` string all fail. It
   only asks when `plugin/` changed, since that is exactly what a user
   receives. It compares against the git index, so it sees what a
   commit will contain and ignores unrelated work in progress.

   `SKIP_VERSION_CHECK=1` bypasses the check entirely. It exists for a clone with
   no tags available; using it to get past a genuine un-bumped version ships a
   change no existing install will receive.

2. **Bring `CHANGELOG.md` up to date.** Move `Unreleased` into a new
   `## vX.Y.Z — <date>` section, with one subsection per skill that changed and a
   `### Repository` subsection for anything that belongs to no skill. Write it
   from the user's point of view: what changed for them, not which files moved.
   Refresh it as work lands rather than composing it at tag time.

   This section becomes the Release notes verbatim in step 7, so the changelog
   and the published notes stay identical by construction rather than by
   remembering to copy one into the other.

   **If the version moved more than once since the last tag, say so in the
   section.** The bump is what ships, so every intermediate version reached
   anyone who updated while it sat on `main`, without ever being tagged. Name it
   and the day it landed, or someone running that version goes looking for its
   section and finds the number nowhere in the file. `1.1.0` is the worked
   example: it shipped on 2026-10-29 and is covered by the `v1.2.0` section.

3. **Sweep the docs for stale wording.** For each behaviour change, grep for the
   old spelling — command names, flags, file paths, prerequisites — across
   `README.md`, `CLAUDE.md`, `docs/`, `plugin/install/`, and every `SKILL.md`.
   `validate.sh` catches a `*.sh` name that no longer ships and a `SKILL.md` that
   names a script by path; it cannot catch a stale sentence.

4. **Check the date.** The `CHANGELOG` heading must be the day you actually tag,
   in the **tagger's local timezone** — not UTC. Every release so far uses the
   local date, and an evening tag from a US timezone has already rolled over in
   UTC, so a reviewer reading GitHub's clock reports the heading as a day behind
   when it is not. Check against the tag rather than against a clock —
   `format:` renders the zone recorded in the tag, where `format-local:` would
   re-render it in whichever zone the reader is sitting in and reintroduce the
   same disagreement:

   ```bash
   git for-each-ref refs/tags/v1.0.0 --format='%(taggerdate:format:%Y-%m-%d %z)'
   ```

   Drift is normal when the entry was drafted early. **If the tag slips past the
   day the heading names, re-date the heading before tagging.** The heading is
   one line to change; published notes are not.

   The heading dates the **tag**, not the day the version reached users — and
   there is no single such day. Whenever the bump lands on `main` before the tag
   is cut, a fresh install gets the new version from that earlier day, and
   anyone already installed gets it the next time they refresh the marketplace.
   That is expected rather than a defect: this section becomes the Release notes
   verbatim, so its heading labels the bookmark being published, and the tag
   itself is the only date a reader can verify.

5. **Review what is about to ship.** `git diff <last-tag>..main` alongside the new
   CHANGELOG section, read together, before anything is tagged.

6. **Tag and push.**

   ```bash
   git tag -a v1.2.0 -m "v1.2.0"
   git push origin v1.2.0
   ```

7. **Publish the GitHub Release.** A pushed tag does *not* create one — they are
   separate objects, and a repository with tags but no Releases shows an empty
   Releases panel, which reads as a project that does not cut releases. Use the
   CHANGELOG section as the body:

   ```bash
   # strip the heading; the release title carries the version
   awk '/^## v1\.2\.0/{f=1;next} /^## /{f=0} f' CHANGELOG.md > /tmp/notes.md
   gh release create v1.2.0 --title "v1.2.0" --notes-file /tmp/notes.md --latest
   ```

   Nothing in the install path depends on this — the marketplace serves from the
   default branch either way. It exists so people can see what the project is at
   and what changed.

   Editing the CHANGELOG section after the Release is published leaves the two
   out of step, which the verbatim rule above exists to prevent. Re-extract and
   push it — both halves, because the extraction is what makes the notes match
   the file again:

   ```bash
   awk '/^## v1\.2\.0/{f=1;next} /^## /{f=0} f' CHANGELOG.md > /tmp/notes.md
   gh release edit v1.2.0 --notes-file /tmp/notes.md
   ```

   The version in both commands has to be one that exists as a heading. An
   `awk` pattern that matches nothing writes an empty file, and
   `gh release edit` accepts it — replacing the published notes with nothing.

## Verifying a release reached users

The honest check is to update as a user would. On a machine that already has
lunar, this one Claude Code command is the whole update. Type it in a session;
it is not shell:

```
/plugin marketplace update lunar-skills
```

Third-party marketplaces have auto-update **off** by default, so nothing moves
until someone runs that. When they do, the new version installs there and then,
with no separate offer to accept. On the 1.6.0 release, the refresh alone took
an install from 1.5.0 to 1.6.0. A machine that has never had lunar adds the
marketplace and runs `/plugin install lunar@lunar-skills` instead.

That updates. It does not confirm. Three checks, in the order worth running
them:

1. **The install record**, which Claude Code writes and is the authoritative
   answer:

   ```bash
   jq '.plugins["lunar@lunar-skills"]' ~/.claude/plugins/installed_plugins.json
   ```

   `version` should be the new one and `installPath` should end in that version.
   `gitCommitSha` is the strongest of the three, because `version` is only what
   `plugin.json` claimed where the sha is what was actually fetched — but read it
   as an identifier, not as a threshold.

   **`version` does not identify a payload here.** The bump lands on `main`
   before the tag is cut, so an install made between the two carries the new
   version against an earlier commit: not the pre-bump tree, and not the tagged
   one either. Requiring a sha at or after the tag would call that stale when it
   is simply a different payload under the same version string, and the sha is
   the only field that says which one. Resolve it against the repository rather
   than against the tag — `git log --oneline <sha>..v<version>` names what the
   install is missing, and nothing means it has the tagged tree.

   `installedAt` keeps the date of the first install, so `lastUpdated` is the
   field that moves on an update.

2. **A capability the release added**, from the shell — a `--help` on a new
   script is enough, and it proves the loaded copy is the new one without
   reading any metadata. Skills and `PATH` load at startup, so restart the
   session after updating or this answers for the old copy.

3. **Which copy loaded**, when the first two disagree:

   ```bash
   adversarial_review_path.sh adversarial-review.workflow.js
   ```

   It resolves from its own `BASH_SOURCE[0]`, so it answers for whichever copy
   actually ran. A path under `~/.claude/plugins/cache/` is the installed one; a
   path inside a checkout means a `directory` marketplace is winning.

**Check 1 is meaningless on a machine that develops this repo.** A `directory`
marketplace loads the working tree, while `/plugin install` also leaves an inert
snapshot in the cache — so `installed_plugins.json` reports whatever was last
installed from GitHub, which can be several versions behind what is running.
Check 3 is what tells them apart.

**The plugin's version does not cover your merged settings.** The templates ship
inside `plugin/`, so the version gates them like any other payload file — a
changed template forces a bump and an update delivers it. What no version field
records is the copy you merged into `~/.claude/settings.json`: a separate file
that nothing updates. So a current plugin carrying a current template, beside a
year-old settings file, looks identical to every check above. What settles it is
whether the allowlist names this release's scripts:

```bash
jq '[.permissions.allow[] | select(startswith("Bash(gh_tasks_"))] | length' \
  ~/.claude/settings.json
```

Seven is the whole set, and anything less is a partially merged template — which
is worse than an unmerged one, because it reads as working until it reaches the
rules that are missing. `1.1.0`'s template carried two of these, the read path,
so a plain `grep -c` over the file answers with a reassuring non-zero while all
five write scripts still prompt. Count the rules inside `permissions.allow`
rather than matches anywhere in the file: the same text in `ask`, in `deny` or
in a hook command is not a grant.

Either way it is unfinished setup rather than a broken skill, and it is the
failure a user is most likely to report as a bug.

## Developing against a local clone

A marketplace whose source is a local directory loads the working tree in place,
so a release is irrelevant there: `/reload-plugins` picks up whatever is on disk.
That is the right setup for working *on* this repo and the wrong one for judging
what a user receives — the version field gates them and not you. Verify a release
the way the section above says, from the published marketplace.
