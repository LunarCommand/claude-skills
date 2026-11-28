// QA-plan engine — the parallel engine behind the qa-plan skill.
//
// Turns a built change (a diff, a PR, a release range) into the checks someone
// should run before deploying it: what to check, who can run it, and what counts
// as evidence that it passed. Each lens is one kind of check and runs as an
// INDEPENDENT agent. Candidates are merged into distinct checks before any are
// verified, then each is refuted from diverse angles and only survivors return.
// The risk order is a proposal: the skill puts it to the user, who sets it.
//
// Invoked by the skill, which confirms scope with the user and passes it in `args`:
//   args.scope     - the target, e.g. "PR #123" or "v1.3.1..v1.4.0"
//   args.context   - the diff stat, the changed files, and what the skill read
//   args.criteria  - acceptance criteria, each marked stated (with its source) or
//                    derived; a derived one must never read as stated
//   args.plan      - the feature plan's Test Definitions and Coverage, or ''
//   args.axes      - { surfaces: [...], environments: [...] } as confirmed
//   args.lenses    - the lens keys the user confirmed. Only these run, and each
//                    one's outcome is returned, so a lens that was left out or
//                    failed is never mistaken for one that found nothing.
//   args.isolate, args.reviewRef, args.baseRef - as in adversarial-review's
//                    engines: isolate runs every agent in its own worktree, cut
//                    from the DEFAULT BRANCH, so reviewRef is what delivers the
//                    change to it.
//
// This is plain JS: no TypeScript, no filesystem, no Date/Math.random.

export const meta = {
  name: 'qa-plan',
  description:
    'Pre-deploy QA plan for a built change: one lens per kind of check proposes verification checks in parallel, duplicates are merged, each check is refuted from three angles, and survivors return with a proposed risk order.',
  phases: [
    { title: 'Generate', detail: 'one agent per confirmed lens, in parallel' },
    { title: 'Merge', detail: 'cluster candidate checks into distinct checks before verifying' },
    { title: 'Verify', detail: 'refute each check; 3 angles for high/medium tier, 2 for low' },
    { title: 'Synthesize', detail: 'propose a risk order and report every lens' },
  ],
}

let a = args || {}
if (typeof a === 'string') {
  try {
    a = JSON.parse(a)
  } catch (e) {
    a = {}
  }
}

const scope = a.scope || 'the current change'
const context =
  a.context ||
  'No context was supplied. Read the change from the refs below before proposing anything.'
const criteria =
  a.criteria ||
  'No acceptance criteria were supplied. Do not invent one: where a check serves no criterion, leave criterion empty.'
const plan = a.plan || ''
const axes = a.axes && typeof a.axes === 'object' ? a.axes : {}
const listOr = (v, fallback) => (Array.isArray(v) && v.length ? v.map(String) : fallback)
const surfaces = listOr(axes.surfaces, ['ui', 'api', 'data', 'config', 'scripts', 'docs'])
// An environment nobody named stays unknown rather than becoming a guessed
// "staging": the skill writes it into Preconditions as something to settle.
const environments = listOr(axes.environments, ['unknown'])

// Isolation and the reviewed refs, handled exactly as adversarial-review's code
// engine handles them; its comments there record why each guard exists.
const ISOLATE = a.isolate === true
const SAFE_REF = /^[A-Za-z0-9][A-Za-z0-9._\/~^@{}+-]{0,254}$/
const isSafeRef = (v) => typeof v === 'string' && v !== '' && SAFE_REF.test(v) && v.indexOf('..') === -1
const REVIEW_REF = isSafeRef(a.reviewRef) ? a.reviewRef : ''
const BASE_REF = isSafeRef(a.baseRef) ? a.baseRef : ''
const REVIEW_REF_REJECTED = !!a.reviewRef && !REVIEW_REF
const BASE_REF_REJECTED = !!a.baseRef && !BASE_REF

// The four mandates below are byte-identical copies of the ones in
// adversarial-review's two engines, and scripts/validate.sh fails if any of the
// three drifts. The reasoning behind each is recorded beside it there.
const WORKTREE_REF_MANDATE = !ISOLATE
  ? ''
  : '\n\n## Your checkout probably does NOT contain the change (critical)\n' +
    'You are running in an isolated git worktree cut from the repository\'s ' +
    'DEFAULT BRANCH, not from the branch under review. If the change lives on a ' +
    'feature branch, the files in your working directory are the PRE-CHANGE ' +
    'versions.\n' +
    (REVIEW_REF
      ? 'The change under review is at ref: ' +
        REVIEW_REF +
        '.\n' +
        (BASE_REF ? 'Diff it against: ' + BASE_REF + '.\n' : '')
      : (REVIEW_REF_REJECTED
          ? 'A reviewRef WAS supplied but was refused as unsafe to interpolate ' +
            'into a command, so it has been dropped. Do not assume the working ' +
            'copy holds the change: it almost certainly does not. Say in every ' +
            'finding that the reviewed ref was unavailable.\n'
          : 'The skill did not pass a reviewRef; derive it from the scope ' +
            'description and say so in your finding if you could not.\n')) +
    'Therefore:\n' +
    '- Read changed files with `git show <reviewRef>:<path>`, NOT by opening the ' +
    'path directly.\n' +
    '- Get the diff with `git diff <baseRef> <reviewRef>`.\n' +
    '- NEVER conclude "the file does not contain X", "that entry is absent", or ' +
    '"the premise is factually false" from your working copy. Re-check against ' +
    'the ref first. Refuting a real finding on wrong-tree evidence is the single ' +
    'most damaging thing you can do here.\n' +
    '- Unchanged collaborator files ARE valid to read directly: they are the same ' +
    'on both refs. It is the CHANGED files that require the ref.'

const ABSENCE_SEARCH_MANDATE =
  '\n\n## An absence claim has to be searched, not asserted\n' +
  'If the finding asserts something is ABSENT (untested, unguarded, unhandled, ' +
  'undocumented), go look for the thing it says is missing before accepting it: ' +
  'name the test, guard or section that would have to exist, then search for it. ' +
  'An existing test refutes the finding only if it covers the thing the finding ' +
  'names, though it may cover it indirectly, and "I did not see one" is not a ' +
  'search. Absence claims are the easiest to state and the least often checked.' +
  (!REVIEW_REF
    ? ''
    : '\nSearch at the reviewed ref, not your working copy: list with ' +
      '`git ls-tree -r --name-only ' +
      REVIEW_REF +
      '` and read with `git show ' +
      REVIEW_REF +
      ':<path>`. A search of the wrong tree refutes nothing, in either ' +
      'direction — what you find there may not exist in the reviewed state, and ' +
      'what you fail to find may have been added by the change.')

const TIP_RECHECK_MANDATE = !REVIEW_REF
  ? ''
  : '\n\n## Check the finding against the current tip, not just the reviewed ref\n' +
    'The reviewed ref is ' +
    REVIEW_REF +
    ', which may be behind the branch tip. Before returning real=true:\n' +
    '- Find the branches that contain it: `git branch -a --contains ' +
    REVIEW_REF +
    '`. Ignore any `worktree-*` entry: those are this run\'s own sandboxes.\n' +
    '- The branch under review is authoritative. Another branch may also contain ' +
    'the ref — a colleague\'s spike, a merge into the default branch — and a fix ' +
    'that exists only there does NOT help the caller, who is about to merge the ' +
    'branch under review. Re-check on that branch, not on whichever one is newest.\n' +
    '- List its true descendants: `git log --oneline --ancestry-path ' +
    REVIEW_REF +
    '..<branch>`, naming the branch explicitly.\n' +
    '- **If that prints nothing, the reviewed ref IS that branch\'s tip. The check ' +
    'is DONE and the finding stands on its own merits — say nothing further about ' +
    'the tip.** A commit is not its own descendant, so an empty list here is the ' +
    'normal, healthy case, not a failure.\n' +
    '- If it does list commits, confirm the candidate before reading it: ' +
    '`git merge-base --is-ancestor ' +
    REVIEW_REF +
    ' <tip>` must succeed. A tip that fails is not a descendant, the change was ' +
    'never on it, and the finding will look absent there because you are reading ' +
    'the wrong tree — which refutes NOTHING.\n' +
    '- Only then re-check with `git show <tip>:<path>`. If it has genuinely been ' +
    'fixed, mark real=false and name the commit that fixed it.\n' +
    '- If no branch contains the ref, or a command errors, the check is SKIPPED, ' +
    'not passed. Say so and judge the finding on the reviewed ref alone. An error ' +
    'is not a negative result.\n' +
    (ISOLATE
      ? 'Never write the range with the right side omitted: a bare `' +
        REVIEW_REF +
        '..` means `' +
        REVIEW_REF +
        '..HEAD`, and under isolation HEAD is the DEFAULT BRANCH, not the branch ' +
        'under review, so it answers a different question.\n'
      : 'Name the right side of the range explicitly rather than relying on HEAD, ' +
        'so the check does not depend on which branch happens to be checked out.\n') +
    'Only an actual fix on the branch under review refutes. Do not use this ' +
    'against a finding that is merely harder to see at the tip, and never on ' +
    'evidence from a tree that does not descend from the reviewed ref: only an ' +
    'actual fix counts.'

const REF_SCOPE_MANDATE = !(REVIEW_REF || BASE_REF)
  ? ''
  : '\n\n## The refs that bound this review\n' +
    (REVIEW_REF ? 'The change under review is at ref: ' + REVIEW_REF + '.\n' : '') +
    (BASE_REF ? 'Its already-reviewed baseline is: ' + BASE_REF + '.\n' : '') +
    (REVIEW_REF && BASE_REF
      ? 'Scope your review to `git diff ' + BASE_REF + ' ' + REVIEW_REF + '`. ' +
        'Anything outside that diff is context you may read, not the change ' +
        'under review.\n'
      : '')

const READ_ONLY_MANDATE =
  '\n\n## You are READ-ONLY (non-negotiable)\n' +
  'You are reviewing a working tree that may contain UNCOMMITTED work with no ' +
  'backup. Anything you revert is gone permanently.\n' +
  'NEVER run: git checkout, git restore, git stash, git reset, git clean, ' +
  'git apply, git revert, or any other command that writes to the working tree. ' +
  'Do not create, edit, move, or delete files. Do not run formatters, linters ' +
  'with --fix, codemods, or test runs that rewrite fixtures/snapshots.\n' +
  'To read a different version of a file, use `git show <ref>:<path>` — it ' +
  'writes nothing. To see what changed, use `git diff` / `git log -p`.\n' +
  'SUBMODULES ARE OFF LIMITS ENTIRELY. Never create, move, delete, or symlink ' +
  'anything inside a git submodule, and never change what commit one points at. ' +
  'A submodule is usually a pinned dependency (a spec, a vendored library) that ' +
  'the host repo treats as read-only, and worktree isolation does NOT sandbox ' +
  'it — a write there lands in the real checkout. This has happened: an agent ' +
  'left a symlink pointing a submodule directory at itself, which makes every ' +
  'later tree walk recurse forever. Read submodule files, write nothing.\n' +
  'If verifying a claim seems to REQUIRE mutating the tree, do not do it: ' +
  'lower your confidence, say in the finding what you could not verify and why, ' +
  'and move on. An honestly-hedged finding is worth far more than a destroyed ' +
  'working tree.' +
  // Folded in here rather than appended at each agent() call: every prompt in
  // this workflow already ends with READ_ONLY_MANDATE, so these reach all of
  // them (lenses, merge, verify) with no call site to keep in sync.
  // WORKTREE_REF_MANDATE is empty when isolation is off, where the working copy
  // IS the reviewed state; REF_SCOPE_MANDATE is empty when no refs were passed.
  REF_SCOPE_MANDATE +
  WORKTREE_REF_MANDATE

// One lens per kind of check, which is the matrix's kind axis. `always` lenses
// are proposed for every target; `deploy` is proposed when the change carries a
// migration, config, environment variables, infrastructure or a version bump.
// The skill proposes, the user confirms, and args.lenses says which run.
const LENSES = [
  {
    key: 'works',
    always: true,
    prompt:
      'LENS: DOES IT WORK. For each acceptance criterion below, propose the check ' +
      'that shows it is met in a running system rather than in a mocked test: the ' +
      'command to run, the request to send, the row to query, the screen to look ' +
      'at. Where no criterion was supplied, read what the change claims to do and ' +
      'check those claims, leaving criterion empty. A criterion you cannot turn ' +
      'into a check is itself worth reporting: propose a check whose summary says ' +
      'what is missing for it to be verifiable.',
    cap:
      'Every acceptance criterion needs at least one check, so return one for each ' +
      'criterion, plus at most 6 more of your most important checks.',
  },
  {
    key: 'edges',
    always: true,
    prompt:
      'LENS: EDGE CASES. For each behaviour the change adds or alters, find the ' +
      'inputs and states at its boundaries: empty, maximum, malformed, duplicated, ' +
      'first run, re-run, concurrent use, unusual characters, time zones, missing ' +
      'permissions. Propose checks only for boundaries this change actually ' +
      'reaches, and say in each which line of the change makes it a boundary.',
  },
  {
    key: 'failure',
    always: true,
    prompt:
      'LENS: FAILURE MODES. For each thing the change depends on — a service, a ' +
      'file, a config value, a network call, a database, a migration — ask what ' +
      'happens when it is missing, slow, wrong, or fails halfway through. Propose ' +
      'checks that force that failure and observe the result: the error a user ' +
      'sees, what is logged, and what state is left behind.',
  },
  {
    key: 'regression',
    always: true,
    prompt:
      'LENS: REGRESSION OF WHAT THE CHANGE DID NOT MEAN TO TOUCH. Find the callers, ' +
      'shared code, configuration, data and documentation the change reaches ' +
      'indirectly. Search for callers at the reviewed ref rather than guessing. ' +
      'For each one at real risk, propose the check that shows its old behaviour ' +
      'still holds. Report what the change could break, not what it changes.',
  },
  {
    key: 'deploy',
    always: false,
    prompt:
      'LENS: DEPLOYING IT. Find what can go wrong in shipping this change even if ' +
      'its code is right: migrations and their order, configuration and ' +
      'environment variables that must exist, feature flags, version numbers, ' +
      'caches, and how it would be rolled back. Propose checks made before or ' +
      'during the deploy, each saying how you would know it had gone wrong.',
  },
]

const KNOWN = LENSES.map((l) => l.key)
const requested = listOr(a.lenses, LENSES.filter((l) => l.always).map((l) => l.key))
const activeLenses = LENSES.filter((l) => requested.indexOf(l.key) !== -1)
const unknownLenses = requested.filter((k) => KNOWN.indexOf(k) === -1)

const TIERS = ['high', 'medium', 'low']
const CHECK_PROPERTIES = {
  summary: { type: 'string', description: 'One sentence: what to check' },
  kind: { type: 'string', enum: KNOWN, description: 'The lens this check belongs to' },
  surface: { type: 'string', description: 'One of the surfaces listed in the prompt' },
  environment: { type: 'string', description: 'One of the environments listed in the prompt' },
  runner: { type: 'string', enum: ['agent', 'human'] },
  steps: { type: 'string', description: 'Concrete steps for someone who did not build the change' },
  evidence: {
    type: 'string',
    description: 'The observable result that shows the check passed: output, a row, a status code, a screen',
  },
  file: { type: 'string', description: 'Repo-relative path of the changed code this check covers' },
  line: { type: 'integer', description: '1-indexed line in that file' },
  risk: { type: 'string', description: 'What goes wrong after deploying if this is not checked' },
  tier: { type: 'string', enum: TIERS, description: 'Proposed: high means it must pass before deploying' },
  criterion: { type: 'string', description: 'The acceptance criterion ID it serves, or empty' },
  existing_coverage: {
    type: 'string',
    description: 'Path of an existing automated test that already proves this, found at the reviewed ref, or empty',
  },
}
const CHECK_REQUIRED = [
  'summary', 'kind', 'surface', 'environment', 'runner', 'steps', 'evidence',
  'file', 'line', 'risk', 'tier', 'criterion', 'existing_coverage',
]
const checksSchema = (required, properties) => ({
  type: 'object',
  additionalProperties: false,
  required: ['checks'],
  properties: {
    checks: { type: 'array', items: { type: 'object', additionalProperties: false, required, properties } },
  },
})
const CHECKS_SCHEMA = checksSchema(CHECK_REQUIRED, CHECK_PROPERTIES)
// After the merge a check carries every kind its cluster came from, in place of one.
const MERGED_PROPERTIES = { ...CHECK_PROPERTIES }
delete MERGED_PROPERTIES.kind
MERGED_PROPERTIES.kinds = {
  type: 'array',
  minItems: 1,
  items: { type: 'string', enum: KNOWN },
  description: 'Every kind found among the checks merged into this one',
}
const MERGED_SCHEMA = checksSchema(
  CHECK_REQUIRED.map((f) => (f === 'kind' ? 'kinds' : f)),
  MERGED_PROPERTIES
)
const withKinds = (c) => {
  const out = { ...c, kinds: [c.kind] }
  delete out.kind
  return out
}

const VERDICT_SCHEMA = {
  type: 'object',
  additionalProperties: false,
  required: ['real', 'reason'],
  properties: {
    real: { type: 'boolean', description: 'True if the check survives this refutation angle' },
    reason: { type: 'string', description: 'Why it survives or is refuted' },
  },
}

// The same three angles and voting as adversarial-review's engines, worded for a
// proposed check rather than a defect: a check has no fix to judge, so `regress`
// asks whether the check is needed at all. Each engine words its angles for its
// own target; only the four mandates above are shared verbatim.
const ANGLES = [
  {
    key: 'reproduce',
    ask: 'Could the named runner actually perform these steps and observe the stated evidence? Evidence nobody can observe ("it works", "no errors", "looks right") makes the check unperformable: mark real=false and say what observable result would replace it. Steps that need access the context does not provide are NOT grounds for real=false — they are a precondition to record, so say which one.',
  },
  {
    key: 'regress',
    ask: 'Is this check needed? It is not if another check already verifies the same thing, or if it restates the change rather than testing it. An existing automated test that already proves it does NOT make it unnecessary — running that test is cheap evidence — but its existing_coverage must then name that test. Mark real=false only for a check that adds nothing.',
  },
  {
    key: 'claim-true',
    ask: 'Is what this check rests on true, under a PLAIN reading of the change at the reviewed ref? A check about behaviour the change does not reach is noise. An existing_coverage that names a test which does not exist, or does not cover what the check names, is false: mark real=false, because a QA plan must never claim coverage nobody found.',
  },
]

const checkPrompt = (lens) =>
  'You are proposing verification checks for a change that is about to be ' +
  'deployed. A check is something a person, or an agent working for them, does ' +
  'to get evidence the change works before it ships: run a command, call an API, ' +
  'query the database, click through a flow, read a log. You are not reviewing ' +
  'the code for defects, and you must not run anything yourself.\n\n' +
  lens.prompt +
  '\n\n## The change\nScope: ' +
  scope +
  '\n\n' +
  context +
  '\n\n## Acceptance criteria\n' +
  criteria +
  (plan ? '\n\n## The feature plan\'s own tests, for comparison\n' + plan : '') +
  '\n\n## Axes\nSurfaces: ' +
  surfaces.join(', ') +
  '\nEnvironments: ' +
  environments.join(', ') +
  '\n\nFor every check give: summary; kind "' +
  lens.key +
  '"; surface and environment from the lists above; runner "agent" only if an ' +
  'agent with a shell, this repository and the tools the context names can do it ' +
  'end to end and read the result, otherwise "human"; steps concrete enough for ' +
  'someone who did not build the change; evidence that can be observed, never ' +
  '"it works"; the file and line of the change it covers; risk, meaning what goes ' +
  'wrong after deploying if nobody checks; a proposed tier, high meaning it must ' +
  'pass before deploying; criterion, the ID it serves or empty; and ' +
  'existing_coverage, the path of an automated test you FOUND at the reviewed ref ' +
  'that already proves it, or empty. Never name a test you did not find. ' +
  (lens.cap || 'Return at most your 6 most important checks; an empty list is an honest answer.') +
  READ_ONLY_MANDATE

// --- Generate ---
phase('Generate')
if (ISOLATE && !REVIEW_REF && !REVIEW_REF_REJECTED) {
  log(
    'WARNING: isolate is on but no reviewRef was passed. Every agent is running in ' +
      'a worktree cut from the DEFAULT BRANCH, which does not contain the change. ' +
      'Checks from this run are unreliable unless the change was supplied in full ' +
      'via args.context.'
  )
}
if (REVIEW_REF_REJECTED || BASE_REF_REJECTED) {
  log(
    'WARNING: ' +
      (REVIEW_REF_REJECTED ? 'reviewRef ' : '') +
      (REVIEW_REF_REJECTED && BASE_REF_REJECTED ? 'and ' : '') +
      (BASE_REF_REJECTED ? 'baseRef ' : '') +
      'was supplied but refused as unsafe to interpolate into a command, so the ' +
      'checks that depend on it are disabled for this run.'
  )
}
if (unknownLenses.length) {
  log('WARNING: unknown lens keys ignored: ' + unknownLenses.join(', ') + ' (known: ' + KNOWN.join(', ') + ')')
}
log(
  'QA plan for ' + scope + ' — ' + activeLenses.length + ' lens(es): ' +
    activeLenses.map((l) => l.key).join(', ') +
    '; surfaces ' + surfaces.join(', ') + '; environments ' + environments.join(', ')
)

const lensResults = await parallel(
  activeLenses.map((lens) => () =>
    agent(checkPrompt(lens), {
      label: 'lens:' + lens.key,
      phase: 'Generate',
      schema: CHECKS_SCHEMA,
      isolation: ISOLATE ? 'worktree' : undefined,
    })
  )
)

// Every lens leaves with a status. A lens that failed and one that was left out
// both mean nobody looked, and the skill writes their matrix cells as
// "not assessed" so they never read as cells with nothing to check.
const lensStatus = LENSES.map((lens) => {
  const i = activeLenses.indexOf(lens)
  if (i === -1) return { key: lens.key, status: 'left-out', candidates: 0 }
  const r = lensResults[i]
  if (!r || !Array.isArray(r.checks)) return { key: lens.key, status: 'failed', candidates: 0 }
  return { key: lens.key, status: r.checks.length ? 'ran' : 'ran-empty', candidates: r.checks.length }
})
const rawChecks = activeLenses.flatMap((lens, i) => {
  const r = lensResults[i]
  return r && Array.isArray(r.checks) ? r.checks.map((c) => ({ ...c, kind: lens.key })) : []
})
const failedLenses = lensStatus.filter((s) => s.status === 'failed').map((s) => s.key)
if (failedLenses.length) {
  log('WARNING: lens(es) returned nothing and are reported as failed, not empty: ' + failedLenses.join(', '))
}

const finish = (extra) => ({
  scope: scope,
  surfaces: surfaces,
  environments: environments,
  lenses: lensStatus,
  unknownLenses: unknownLenses,
  ...extra,
})

if (!rawChecks.length) {
  log('No checks proposed.')
  return finish({ checks: [], refuted: [], unverified: [], lost: 0 })
}

// --- Merge (before verify) ---
// Independent lenses propose the same check in different words. Merging first
// means each distinct check is verified once, not once per duplicate.
phase('Merge')
let distinct = rawChecks.map(withKinds)
if (rawChecks.length > 1) {
  const merged = await agent(
    'You are the merge stage of a pre-deploy QA plan. Independent lenses proposed ' +
      'the checks below, and several likely verify the SAME thing in different ' +
      'words. Cluster those and emit exactly ONE check per distinct thing to ' +
      'verify: keep the most concrete steps, the most observable evidence and the ' +
      'HIGHEST tier in the cluster, and list in kinds EVERY kind found in the ' +
      'cluster, since each kind is a column of the coverage matrix and a kind ' +
      'dropped here reads as a lens that found nothing. Keep an existing_coverage ' +
      'only if a check in the cluster named it. Do not drop any distinct check, do ' +
      'not merge checks that verify different things, and do not merge checks that ' +
      'serve different acceptance criteria. ' +
      'Checks:\n\n' +
      JSON.stringify(rawChecks, null, 2) +
      READ_ONLY_MANDATE,
    {
      label: 'merge',
      phase: 'Merge',
      schema: MERGED_SCHEMA,
      effort: 'low',
      isolation: ISOLATE ? 'worktree' : undefined,
    }
  )
  if (merged && merged.checks && merged.checks.length) {
    distinct = merged.checks
  }
}

// --- Verify ---
// High and medium checks face all three angles and survive on a majority of the
// verifiers that returned a verdict; a low-tier check faces claim-true and
// regress and needs both. A panel where nobody answered is unverified, not refuted.
phase('Verify')
const verified = await parallel(
  distinct.map((c) => () => {
    const angles = c.tier === 'low' ? [ANGLES[2], ANGLES[1]] : ANGLES
    return parallel(
      angles.map((ang) => () =>
        agent(
          'Adversarially REFUTE this proposed pre-deploy check via the "' +
            ang.key +
            '" angle.\n\nCheck: ' +
            c.summary +
            '\nKinds: ' + c.kinds.join(', ') + '; surface: ' + c.surface + '; environment: ' + c.environment +
            '; runner: ' + c.runner +
            '\nCovers: ' + c.file + ':' + c.line +
            '\nSteps: ' + c.steps +
            '\nEvidence it passed: ' + c.evidence +
            '\nExisting coverage claimed: ' + (c.existing_coverage || 'none') +
            '\n\n' +
            ang.ask +
            '\n\nJudge VALIDITY, not importance: a correct but low-value check is ' +
            'real and stays at a low tier. Return a verdict.' +
            ABSENCE_SEARCH_MANDATE +
            TIP_RECHECK_MANDATE +
            READ_ONLY_MANDATE,
          {
            label: 'verify:' + ang.key + ':' + c.kinds[0],
            phase: 'Verify',
            schema: VERDICT_SCHEMA,
            effort: 'low',
            isolation: ISOLATE ? 'worktree' : undefined,
          }
        )
      )
    ).then((votes) => {
      const cast = votes.filter(Boolean)
      const survived = cast.filter((v) => v.real).length
      const need = cast.length === 0 ? 0 : c.tier === 'low' ? cast.length : Math.floor(cast.length / 2) + 1
      return {
        check: c,
        panel: { asked: angles.length, cast: cast.length },
        unverified: cast.length === 0,
        survives: cast.length > 0 && survived >= need,
        votes: cast.map((v) => ({ real: v.real, reason: v.reason })),
      }
    })
  })
)

// --- Synthesize ---
phase('Synthesize')
const settled = verified.filter(Boolean)
const lost = distinct.length - settled.length
if (lost > 0) {
  log(
    'WARNING: ' + lost + ' of ' + distinct.length + ' checks vanished in the verify ' +
      'phase. They are neither confirmed nor refuted, so this plan is incomplete.'
  )
}
const rank = { high: 0, medium: 1, low: 2 }
const tierOf = (c) => (rank[c.tier] === undefined ? 3 : rank[c.tier])
// A proposal only: the skill presents this order and the user sets the real one.
const checks = settled
  .filter((x) => x.survives)
  .map((x) => ({ ...x.check, panel: x.panel }))
  .sort((p, q) => tierOf(p) - tierOf(q))
// Refuted checks are returned with their reasons, because a refutation can be
// wrong too, and one that is cannot be spotted once the check has vanished.
const refuted = settled
  .filter((x) => !x.survives && !x.unverified)
  .map((x) => ({
    summary: x.check.summary,
    kinds: x.check.kinds,
    tier: x.check.tier,
    refutations: x.votes.filter((v) => !v.real).map((v) => v.reason),
  }))
const unverified = settled.filter((x) => x.unverified).map((x) => ({ ...x.check, panel: x.panel }))

log(
  'Kept ' + checks.length + ' check(s)' +
    (refuted.length ? '; ' + refuted.length + ' refuted (returned with reasons)' : '') +
    (unverified.length ? '; ' + unverified.length + ' UNVERIFIED (no verifier returned a verdict)' : '')
)

return finish({ checks: checks, refuted: refuted, unverified: unverified, lost: lost })
