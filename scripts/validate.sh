#!/usr/bin/env bash
# validate.sh — mechanical checks for this repo.
#
# There is no test suite here (the artifacts are Markdown contracts and bash
# scripts), but several invariants ARE checkable, and each check below maps to a
# class of bug that has actually shipped from this repo before:
#
#   - a permission allowlist naming a script that does not exist (typo)
#   - macOS cruft / personal paths committed into a public repo
#   - a workflow JS file using an API that breaks Workflow-tool resume
#   - a SKILL.md whose frontmatter name does not match its directory
#   - a marketplace entry whose name disagrees with the manifest it points at,
#     or a SKILL.md sitting outside the plugin root, where it never loads
#   - a shipped change without a plugin version bump, which strands every user
#     who already installed it (see docs/RELEASING.md)
#
# Usage:
#   scripts/validate.sh            # everything
#   scripts/validate.sh --quick    # skips the acceptance suites (pre-commit hook)
#
# --quick skips both acceptance suites. What remains is syntactic apart from a
# few checks that assert on what one script or command prints, so a green
# --quick run says the artifacts are spelled correctly and almost nothing about
# whether they behave. The suites are about half the full run between them, the
# mutation-test one being most of that, which is why the pre-commit hook does
# not carry them: a hook earns its place by being fast and dependable, and a
# behavioural failure belongs where it gets investigated rather than bypassed.
# CI runs both.
#
# Environment:
#   SHELLCHECK_SEVERITY=error   stage a noisy new script without failing the run
#   SHELLCHECK_OPTIONAL=1       tolerate shellcheck being absent (normally fatal)
#   SKIP_VERSION_CHECK=1        bypass the plugin version-bump check; for a clone
#                               with no tags, not for skipping a real bump
#   YAML_OPTIONAL=1             tolerate pyyaml being absent, which means the
#                               SKILL.md frontmatter is never parsed (normally fatal)
#
# Exit code is non-zero if any check FAILS. Warnings do not fail the run.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

QUICK=false
[[ "${1:-}" == "--quick" ]] && QUICK=true

fails=0
warns=0
if [[ -t 1 ]]; then R=$'\033[31m'; G=$'\033[32m'; Y=$'\033[33m'; B=$'\033[1m'; N=$'\033[0m'
else R=''; G=''; Y=''; B=''; N=''; fi
pass()    { printf '  %sok%s    %s\n' "$G" "$N" "$1"; }
fail()    { printf '  %sFAIL%s  %s\n' "$R" "$N" "$1"; fails=$((fails + 1)); }
warn()    { printf '  %swarn%s  %s\n' "$Y" "$N" "$1"; warns=$((warns + 1)); }
section() { printf '\n%s%s%s\n' "$B" "$1" "$N"; }

# --------------------------------------------------------------------------
section "Shell scripts"
# --------------------------------------------------------------------------
# `mapfile` is bash 4; macOS ships 3.2, where it does not exist. With no `set -e`
# the run continued past the failure into an unset SH_FILES, so every check below
# this line was skipped on a Mac — reported as a pass on bash 4.4+, which stopped
# treating an unset array under `set -u` as an error.
# Ask git what this repo actually ships, rather than walking the filesystem. A
# plain `find . -name '*.sh'` also descended into .claude/worktrees/, where the
# adversarial-review skill puts its throwaway checkouts -- so running this while
# a review was in flight linted seven extra copies of every script, taken from
# the DEFAULT BRANCH, under paths that look local. A failure there would have
# been someone else's code reported as yours. CI never sees it, because no
# worktrees exist there.
SH_FILES=()
while IFS= read -r -d '' f; do
  SH_FILES+=("./$f")
done < <(git ls-files -c -o --exclude-standard -z -- '*.sh' 2>/dev/null)
if [[ ${#SH_FILES[@]} -eq 0 ]]; then
  # Not a git checkout: fall back, but prune the same directories by hand.
  while IFS= read -r f; do
    SH_FILES+=("$f")
  done < <(find . -name '*.sh' -not -path './.git/*' -not -path './.claude/*' | sort)
fi
# Say the property out loud rather than trusting the command above to keep it.
sh_stray=''
for f in ${SH_FILES[@]+"${SH_FILES[@]}"}; do
  case $f in (*/.claude/*|./.git/*) sh_stray="$sh_stray $f" ;; esac
done
[[ -z "$sh_stray" ]] && pass "discovery   ${#SH_FILES[@]} shell file(s), none from a review worktree" \
  || { fail "discovery picked up files that are not this repo's:"; printf '%s\n' $sh_stray | sed 's/^/        /'; }

# The ${a[@]+"${a[@]}"} guard is for the same bash 3.2: there, expanding an empty
# array under `set -u` is itself an "unbound variable" error.
for f in ${SH_FILES[@]+"${SH_FILES[@]}"}; do
  if err=$(bash -n "$f" 2>&1); then pass "syntax      $f"
  else fail "syntax      $f"; printf '%s\n' "$err" | sed 's/^/        /'; fi
done

if command -v shellcheck >/dev/null 2>&1; then
  # WHICH shellcheck ran is part of the result. Two of the three lint runs in
  # this project were 0.9.0 from apt (local and the Linux CI job) and only the
  # macOS job had 0.10.x from brew -- so a redirection bug that writes an error
  # message into the file being restored was invisible to two of them and
  # reported by the third, after the commit. A clean run that does not say what
  # checked it invites reading it as stronger than it is.
  sc_version=$(shellcheck --version 2>/dev/null | awk '/^version:/{print $2}')
  sc_version="${sc_version:-unknown}"
  # SC2327/SC2328 arrived in 0.10.0. Below that the lint is a subset of what CI
  # applies, which is worth saying out loud rather than discovering on a push.
  case $sc_version in
    (unknown|0.[0-9].*) warn "shellcheck $sc_version is older than the 0.10.0 CI pins — some checks (e.g. SC2327/SC2328) will not run here" ;;
  esac
  # The scripts were clean at `warning` on the first CI run, so that is the
  # gate. Loosen with SHELLCHECK_SEVERITY=error only to stage a noisy import.
  sev="${SHELLCHECK_SEVERITY:-warning}"
  for f in ${SH_FILES[@]+"${SH_FILES[@]}"}; do
    if out=$(shellcheck --severity="$sev" --format=gcc "$f" 2>&1); then pass "shellcheck  $f  [$sc_version]"
    else fail "shellcheck  $f"; printf '%s\n' "$out" | sed 's/^/        /'; fi
  done
  if [[ "$sev" == "error" ]]; then
    for f in ${SH_FILES[@]+"${SH_FILES[@]}"}; do
      if ! out=$(shellcheck --severity=warning --format=gcc "$f" 2>&1); then
        warn "shellcheck  $f — non-blocking findings:"
        printf '%s\n' "$out" | sed 's/^/        /'
      fi
    done
  fi
elif [[ -n "${SHELLCHECK_OPTIONAL:-}" ]]; then
  warn "shellcheck not installed — lint skipped (SHELLCHECK_OPTIONAL is set)"
else
  # Deliberately a failure, not a warning. A machine without shellcheck still
  # passed the pre-commit hook, so unlinted shell reached the push and CI was
  # the first thing to see it. A skipped check should not look like a clean run.
  fail "shellcheck not installed — no shell linting happened"
  printf '        %s\n' \
    "Install it:  sudo apt-get install -y shellcheck  (or: brew install shellcheck)" \
    "Or skip deliberately:  SHELLCHECK_OPTIONAL=1 scripts/validate.sh"
fi

# Non-portable idioms. This workstation is Linux, so these pass locally and fail
# on a user's Mac. The macOS CI job is what catches them for real; this scan is
# the local approximation that fires before a push, and it names the idiom
# instead of leaving you to read a failure log from a machine you do not have.
# Nothing in this repo is exempt, scripts/ included: the repo is public, so this
# script runs on every contributor's machine. Exempting it is how a bash 4
# builtin sat in validate.sh from its first commit until a macOS user hit it.
# `\\x` covers sed/printf hex escapes: GNU substitutes the byte, BSD emits the
# literal characters, which is a SILENT wrong answer rather than an error.
# grep's -P is matched inside a bundled short-option run (-oP, -qP), not just
# alone. timeout/realpath/base64 -w are GNU coreutils, absent on a stock macOS.
GNU_RE="find [^|]*-printf|sed -i |sed -r |date -d |date --date|readlink -f"
GNU_RE="$GNU_RE|grep -[a-zA-Z]*P|stat -c|mktemp -p|xargs -[a-zA-Z]*r|--iso-8601"
# A template-less mktemp is GNU defaulting to tmp.XXXXXXXXXX; BSD mktemp(1)
# requires a template or -t, so `$(mktemp)` aborts a `set -e` script on a Mac at
# its first temporary file.
GNU_RE="$GNU_RE|mktemp([[:space:]]+-[dqu]+)*[[:space:]]*(\\)|;|\\||&|$)"
# timeout/realpath only in command position — otherwise the word "timeout" in
# an error message matches.
GNU_RE="$GNU_RE|\\\\x[0-9a-fA-F][0-9a-fA-F]|base64 -w"
GNU_RE="$GNU_RE|(^|[|;&(]|&&|\\\$\\()[[:space:]]*(timeout|realpath)[[:space:]]"
# bash 4 features. macOS ships 3.2.57 and Apple has not shipped a newer bash
# since, for licensing reasons, so 3.2 is the floor for anything a Mac runs.
# Word boundaries are spelled out rather than with \b, which is a GNU extension
# absent from POSIX ERE: on a grep without it the pattern simply stops matching,
# and a scan that finds nothing is indistinguishable from a clean tree.
BASH4_RE="(^|[^[:alnum:]_])(mapfile|readarray)([^[:alnum:]_]|$)"
BASH4_RE="$BASH4_RE|(declare|local|typeset) -A|shopt -s globstar"
BASH4_RE="$BASH4_RE|^[[:space:]]*coproc[[:space:]]|;;&|wait -n|\\[\\[ -v "
# ${v,,} and ${v^^} case conversion, with or without an array subscript.
BASH4_RE="$BASH4_RE|\\\$\\{[A-Za-z_][A-Za-z0-9_]*(\\[[^]]*\\])?[,^]"
PORT_RE="$GNU_RE|$BASH4_RE"

# Positive control. Every check below reports "nothing found" both when the tree
# is clean and when the pattern has quietly stopped matching — and the two are
# indistinguishable in a green run, which is how a GNU-only \b could have gone
# unnoticed on the one platform this scan exists to protect. So assert the
# pattern still matches known-bad input before any clean result is believed.
port_canary='mapfile -t X; declare -A M; find . -printf "%f"; echo "${v,,}"'
canary_hits=$(printf '%s\n' "$port_canary" | grep -cE "$PORT_RE" || true)
[[ "$canary_hits" -ge 1 ]] \
  && pass "portability regex matches its canary (scan is live)" \
  || fail "portability regex matched NOTHING in known-bad input — this grep lacks a feature the pattern uses, so a clean result below is meaningless"

# BRE alternation is its own check rather than a PORT_RE entry, because `\|`
# is a GNU sed/grep extension in a BASIC expression and a literal pipe in an
# EXTENDED one. Only the first is a bug, and the two are told apart by whether
# the line asks for -E, which a single pattern cannot express. This check exists
# because the scan above missed it and a `\|` shipped: on BSD the alternation
# matches a literal pipe, so a filter silently stops filtering and a scan that
# finds nothing reads exactly like a clean tree.
bre_pat='\\|'
bre_canary="grep -q 'a\|b' f; sed -n 's/x\|y//p' f"
bre_canary_hits=$(printf '%s\n' "$bre_canary" | grep -c "$bre_pat" || true)
[[ "$bre_canary_hits" -ge 1 ]] \
  && pass "BRE-alternation regex matches its canary (scan is live)" \
  || fail "BRE-alternation scan matched NOTHING in known-bad input, so a clean result below is meaningless"

bres=""
shopt -s nullglob
for f in ./*.sh ./*/*.sh ./*/*/*.sh ./*/*/*/*.sh .githooks/pre-commit; do
  [[ -f "$f" ]] || continue
  # Comments and this file's own pattern definitions are blanked first: it
  # documents and defines the idiom it forbids, so it matches itself otherwise.
  hits=$(sed -E -e 's/^[[:space:]]*#.*//' \
                -e 's/^(GNU_RE|BASH4_RE|PORT_RE|port_canary|bre_pat|bre_canary|bre_canary_hits)=.*//' "$f" \
    | grep -n "$bre_pat" \
    | grep -v '\-[a-zA-Z]*E' || true)
  [[ -n "$hits" ]] && bres+="$f:$hits"$'\n'
done
shopt -u nullglob
[[ -z "$bres" ]] && pass "no BRE alternation outside an extended expression" || {
  fail "BRE alternation (\\| is GNU-only in a basic expression; use -E):"
  printf '%s\n' "$bres" | sed 's/^/        /'
}

gnuisms=""
shopt -s nullglob
# Every shell artifact in the repo, plus SKILL.md, which ships shell the agent
# runs verbatim.
for f in plugin/bin/*.sh plugin/bin/lib/*.sh plugin/skills/*/SKILL.md scripts/*.sh .githooks/*; do
  [[ -f "$f" ]] || continue
  # Blank FULL-LINE comments only. Stripping from any '#' also blanked real code
  # — ${#ARR[@]}, ${var#prefix}, and `[[ $# -gt 0 ]]` all contain one — which hid
  # every idiom appearing later on such a line. Blank rather than delete, so the
  # line numbers grep reports still match the file. The GNU_RE/BASH4_RE/PORT_RE
  # assignments, and the canary, are blanked for the same reason: this script
  # defines the patterns it scans for, so its own definitions match themselves.
  # -E, not BRE with \|: alternation via \| is a GNU sed extension that BSD sed
  # does not have, and it would silently fail to blank on a Mac.
  hits=$(sed -E -e 's/^[[:space:]]*#.*//' -e 's/^(GNU_RE|BASH4_RE|PORT_RE|port_canary)=.*//' "$f" \
    | grep -nE "$PORT_RE" || true)
  [[ -n "$hits" ]] && gnuisms+="$f:$hits"$'\n'
done
shopt -u nullglob
[[ -z "$gnuisms" ]] && pass "no GNU-only or bash-4 idioms in any shell artifact" || {
  fail "non-portable idiom (breaks on macOS/BSD, or on bash 3.2):"
  printf '%s\n' "$gnuisms" | sed 's/^/        /'
}

# bash 3.2 finds the end of a $( ), <( ) or >( ) by matching quotes and parens
# without knowing about comments, so a comment there holding an unpaired quote
# or paren is read as code, and the syntax error surfaces wherever the misread
# quoting breaks, often hundreds of lines below. Only the macOS job runs bash
# 3.2, so this scan reads every comment inside one the way bash 3.2 does. The
# canary must have lines 2, 15, 19, 23, 27, 31 and 35 flagged and no others; 23
# sits after a here-string, which a scan taking it for a heredoc never reaches.
# A file that ends inside a string or a heredoc must be reported as misread,
# since it can hide a hit.
cs_tmp=$(mktemp -d "${TMPDIR:-/tmp}/validate-comsub.XXXXXX") \
  || { echo "validate.sh: cannot create a temporary directory under ${TMPDIR:-/tmp}" >&2; exit 1; }
cat > "$cs_tmp/scan.py" <<'COMSUB_PY'
import sys

# Prints each comment inside a $( ) whose quotes or parens bash 3.2 would leave
# unpaired.


def unpaired(text):
    q, depth, i = None, 0, 0
    while i < len(text):
        c = text[i]
        if q == "'":
            if c == "'":
                q = None
        elif c == "\\":
            i += 1
        elif q:
            if c == q:
                q = None
        elif c in "'\"`":
            q = c
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth < 0:
                return True
        i += 1
    return q is not None or depth != 0


def scan(path):
    src = open(path, encoding="utf-8", errors="replace").read()
    n, i, line = len(src), 0, 1
    stack, depth = ["top"], [0]
    heredocs, hits, lost = [], [], None

    def skip_to(j):
        nonlocal i, line
        line += src.count("\n", i, j)
        i = j

    while i < n:
        c, ctx = src[i], stack[-1]
        if c == "\n":
            line += 1
            i += 1
            for delim, strip in heredocs:
                found = False
                while i < n and not found:
                    j = src.find("\n", i)
                    j = n if j < 0 else j
                    body = src[i:j]
                    i, line = j + 1, line + 1
                    found = (body.lstrip("\t") if strip else body) == delim
                lost = lost or (None if found else "a heredoc")
            heredocs = []
            continue
        if c == "\\":
            skip_to(min(i + 2, n))
            continue
        if ctx == "bq":
            if c == "`":
                stack.pop(); depth.pop()
            i += 1
            continue
        if src.startswith("$((", i):
            stack.append("arith"); depth.append(0)
            i += 3
            continue
        if src.startswith("$(", i):
            stack.append("sub"); depth.append(0)
            i += 2
            continue
        if src.startswith("${", i):
            stack.append("param"); depth.append(0)
            i += 2
            continue
        if c == "`":
            stack.append("bq"); depth.append(0)
            i += 1
            continue
        if ctx == "dq":
            if c == '"':
                stack.pop(); depth.pop()
            i += 1
            continue
        if ctx == "arith":
            if c == "(":
                depth[-1] += 1
            elif c == ")":
                if depth[-1]:
                    depth[-1] -= 1
                else:
                    stack.pop(); depth.pop()
                    i += 1
            i += 1
            continue
        if c == "'":
            ansi = i > 0 and src[i - 1] == "$"
            j = i + 1
            while j < n and src[j] != "'":
                j += 2 if (ansi and src[j] == "\\") else 1
            if j >= n:
                lost = lost or "a single-quoted string"
            skip_to(min(j + 1, n))
            continue
        if c == '"':
            stack.append("dq"); depth.append(0)
            i += 1
            continue
        if ctx == "param":
            if c == "}":
                stack.pop(); depth.pop()
            i += 1
            continue
        # ctx is top or sub: shell code, where a comment can start
        if c == "#" and (i == 0 or src[i - 1] in " \t\n;&|("):
            j = src.find("\n", i)
            j = n if j < 0 else j
            if ctx == "sub" and unpaired(src[i:j]):
                hits.append("%s:%d: %s" % (path, line, src[i:j].strip()))
            i = j
            continue
        if src.startswith("<(", i) or src.startswith(">(", i):
            stack.append("sub"); depth.append(0)
            i += 2
            continue
        if src.startswith("<<<", i):
            i += 3
            continue
        if src.startswith("<<", i):
            j = i + 2
            strip = j < n and src[j] == "-"
            j += 1 if strip else 0
            while j < n and src[j] in " \t":
                j += 1
            k = j
            while k < n and src[k] not in " \t\n;&|()<>":
                k += 1
            word = src[j:k].replace("'", "").replace('"', "").replace("\\", "")
            if word:
                heredocs.append((word, strip))
            i = k
            continue
        if ctx == "sub":
            if c == "(":
                depth[-1] += 1
            elif c == ")":
                if depth[-1]:
                    depth[-1] -= 1
                else:
                    stack.pop(); depth.pop()
        i += 1
    # A file that ends inside a string or a substitution was misread somewhere,
    # and a misread file can hide a hit, so it is reported too.
    if stack != ["top"] or heredocs or lost:
        hits.append("%s: the scan ended inside %s, so it misread this file" % (path, lost or stack[-1]))
    return hits


for p in sys.argv[1:]:
    for h in scan(p):
        print(h)
COMSUB_PY
cat > "$cs_tmp/canary.sh" <<'COMSUB_CANARY'
a="$(
  # it's here
  echo x
)"
b="$(
  # a balanced 'quote' and (paren)
  echo y
)"
# it's outside, where a comment is read as one
c="$(cat <<'EOF'
# it's in a heredoc
EOF
)"
d="$(echo "$(
  # an open ( paren
  echo z
)")"
e="$(echo hi)" # it's after the substitution closed
f="$(echo hi # a "quote" left open: "
)"
g="$(grep -c x <<<"$a")"
h="$(
  # it's after a here-string
  echo y
)"
i="$(
  # step a) then (b
  echo y
)"
while read -r l; do :; done < <(
  # don't miss this one
  printf y
)
printf y | tee >(
  # it's in a process substitution too
  cat
) >/dev/null
COMSUB_CANARY
printf 'x="never closed\n' > "$cs_tmp/misread.sh"
printf 'cat <<END\nnever ended\n' > "$cs_tmp/misread-heredoc.sh"
printf "x='never closed\\n" > "$cs_tmp/misread-squote.sh"
shopt -s nullglob
cs_out="$(python3 "$cs_tmp/scan.py" "$cs_tmp/canary.sh" "$cs_tmp/misread.sh" "$cs_tmp/misread-heredoc.sh" \
  "$cs_tmp/misread-squote.sh" \
  plugin/bin/*.sh plugin/bin/lib/*.sh scripts/*.sh .githooks/* 2>&1)"
shopt -u nullglob
cs_canary="$(printf '%s\n' "$cs_out" | grep -F "$cs_tmp/canary.sh:" | cut -d: -f2 | paste -sd' ' -)"
cs_raw="$(printf '%s\n' "$cs_out" | grep -vF "$cs_tmp/" || true)"
rm -rf "$cs_tmp"
if [[ "$cs_canary" != "2 15 19 23 27 31 35" ]]; then
  fail "comsub notes  the canary flagged lines '$cs_canary', want '2 15 19 23 27 31 35', so the scan is not live"
  printf '%s\n' "$cs_out" | sed 's/^/        /'
elif ! printf '%s\n' "$cs_out" | grep -qF "misread.sh: the scan ended inside" \
     || ! printf '%s\n' "$cs_out" | grep -qF "misread-heredoc.sh: the scan ended inside" \
     || ! printf '%s\n' "$cs_out" | grep -qF "misread-squote.sh: the scan ended inside"; then
  fail "comsub notes  a file ending inside a string or a heredoc was not reported as misread"
elif [[ -n "$cs_raw" ]]; then
  fail "comsub notes  bash 3.2 would read these comments inside a substitution as code:"
  printf '%s\n' "$cs_raw" | sed 's/^/        /'
else
  pass "comsub notes  no comment inside a substitution leaves a quote or paren open for bash 3.2"
fi

# --------------------------------------------------------------------------
section "Workflow JS (Workflow-tool constraints)"
# --------------------------------------------------------------------------
shopt -s nullglob
for f in plugin/skills/*/*.workflow.js; do
  if err=$(node --check "$f" 2>&1); then pass "syntax      $f"
  else fail "syntax      $f"; printf '%s\n' "$err" | sed 's/^/        /'; fi

  # Strip // comments so the files' own prose about these APIs is not a hit.
  code=$(sed 's|//.*||' "$f")
  for bad in 'Date\.now\(' 'Math\.random\(' 'new Date\('; do
    if grep -qE "$bad" <<<"$code"; then
      fail "forbidden   ${bad//\\/} in $f — breaks workflow resume"
    fi
  done
  grep -qE '^export const meta = \{' -- "$f" \
    && pass "meta block  $f" \
    || fail "meta block  $f — must open with a pure-literal 'export const meta = {'"

  # phase() calls with no matching meta.phases entry still run, so warn only.
  titles=$(grep -oE "title: '[^']+'" "$f" | sed "s/title: '//; s/'$//" | sort -u)
  calls=$(grep -oE "phase\('[^']+'\)" "$f" | sed "s/phase('//; s/')$//" | sort -u)
  missing=$(comm -13 <(printf '%s\n' "$titles") <(printf '%s\n' "$calls"))
  [[ -n "$missing" ]] && warn "phases      $f — phase() titles absent from meta.phases: $(tr '\n' ' ' <<<"$missing")"
done
shopt -u nullglob

# The resolver finds an engine by bare name across every skill and refuses a
# name it finds twice, so an engine name two skills share is an engine neither
# can launch. Catch that here rather than at someone's first run.
shopt -s nullglob
engine_dupes=$(for f in plugin/skills/*/*.workflow.js; do basename "$f"; done | sort | uniq -d)
shopt -u nullglob
[[ -z "$engine_dupes" ]] \
  && pass "engine names  every *.workflow.js basename is unique across skills" \
  || fail "engine names  bundled by more than one skill, so the resolver refuses them: $(tr '\n' ' ' <<<"$engine_dupes")"

# A skill trusts adversarial_review_path.sh alone to name its engine file, and
# a green syntax check says nothing about what it prints. So run it: each engine
# resolves to its own path in this checkout; a path-shaped or unknown name is
# refused; and a copy of the script answers only for the tree it sits in and
# refuses a name two of that tree's skills share.
resolver=plugin/bin/adversarial_review_path.sh
res_bad=''
shopt -s nullglob
for f in plugin/skills/*/*.workflow.js; do
  want="$(cd "$(dirname "$f")" && pwd)/$(basename "$f")"
  got=$(bash "$resolver" "$(basename "$f")" 2>/dev/null) || got='(refused)'
  [[ "$got" == "$want" ]] || res_bad+="$(basename "$f") resolved to $got, expected $want"$'\n'
done
shopt -u nullglob
for arg in a/b .. . '' /etc/passwd ../bin/adversarial_review_path.sh no-such-engine.workflow.js; do
  if got=$(bash "$resolver" "$arg" 2>/dev/null); then
    res_bad+="accepted '$arg' and printed $got"$'\n'
  fi
done
# An empty path would put every fixture at the filesystem root: no set -e.
res_tmp=$(mktemp -d "${TMPDIR:-/tmp}/validate-resolver.XXXXXX") \
  || { echo "validate.sh: cannot create a temporary directory under ${TMPDIR:-/tmp}" >&2; exit 1; }
mkdir -p "$res_tmp/bin" "$res_tmp/skills/one" "$res_tmp/skills/two"
cp "$resolver" "$res_tmp/bin/"
touch "$res_tmp/skills/one/shared.workflow.js" "$res_tmp/skills/two/shared.workflow.js" \
      "$res_tmp/skills/two/only.workflow.js"
res_copy="$res_tmp/bin/adversarial_review_path.sh"
got=$(bash "$res_copy" only.workflow.js 2>/dev/null) || got='(refused)'
[[ "$got" == "$(cd "$res_tmp" && pwd)/skills/two/only.workflow.js" ]] \
  || res_bad+="a copy did not resolve a name unique in its own tree: $got"$'\n'
if got=$(bash "$res_copy" shared.workflow.js 2>/dev/null); then
  res_bad+="a copy resolved a name two of its skills share: $got"$'\n'
fi
if got=$(bash "$res_copy" adversarial-review.workflow.js 2>/dev/null); then
  res_bad+="a copy answered for a file outside its own tree: $got"$'\n'
fi
# The path guard needs a tree with ONE skill. With two or more, a traversal
# such as ../../secret.txt matches from every skill directory, the duplicate
# refusal rejects it, and the check stays green with the guard deleted.
mkdir -p "$res_tmp/solo/bin" "$res_tmp/solo/skills/only"
cp "$resolver" "$res_tmp/solo/bin/"
touch "$res_tmp/solo/secret.txt"
if got=$(bash "$res_tmp/solo/bin/adversarial_review_path.sh" ../../secret.txt 2>/dev/null); then
  res_bad+="a path-shaped name escaped the skills directory: $got"$'\n'
fi
rm -rf "$res_tmp"
[[ -z "$res_bad" ]] \
  && pass "resolver      each engine resolves in this copy; path-shaped, unknown, shared and foreign names refused" \
  || { fail "resolver      adversarial_review_path.sh answered wrongly:"; printf '%s' "$res_bad" | sed 's/^/        /'; }

# Every engine duplicates the shared refutation mandates, because the Workflow
# runtime has no import mechanism — a script is one file with no filesystem
# access. Duplication drifts: the engines have already shipped with docs
# apologising for a rule one had and another did not. So assert the shared
# constants are byte-identical across all of them, and make the next drift a
# failing build instead of a paragraph explaining itself.
# Named rather than globbed: the check has to notice an engine disappearing, and
# a glob would just compare whatever is left.
PARITY_ENGINES=(
  plugin/skills/adversarial-review/adversarial-review.workflow.js
  plugin/skills/adversarial-review/spec-accept-review.workflow.js
)
parity_missing=0
for e in "${PARITY_ENGINES[@]}"; do [[ -f "$e" ]] || parity_missing=1; done
if [[ $parity_missing -eq 1 ]]; then
  # Not "nothing to do": the check vanishing silently is how an invariant stops
  # being enforced while the suite stays green. If an engine was renamed, this
  # check needs updating with it.
  fail "engine parity an engine file is missing — the parity check cannot run (renamed?)"
else
  if out=$(python3 - "${PARITY_ENGINES[@]}" <<'PARITY' 2>&1
import re, sys, pathlib
ENGINES = sys.argv[1:]
SRC = {e: pathlib.Path(e).read_text() for e in ENGINES}
SHARED = ['WORKTREE_REF_MANDATE', 'ABSENCE_SEARCH_MANDATE', 'TIP_RECHECK_MANDATE', 'REF_SCOPE_MANDATE']

def body(src, name):
    # Capture to the next TOP-LEVEL statement, not to the first blank line. The
    # blank-line form silently shrank the compared region the moment anyone put a
    # blank line inside a constant for readability, and drift past that point then
    # passed green — a check that quietly stops checking.
    m = re.search(r'^const ' + name + r'\b.*?(?=\n(?:const |// |phase\(|\Z))', src, re.S | re.M)
    return m.group(0) if m else None

bad = []
ref = ENGINES[0]
for name in SHARED:
    bodies = {e: body(SRC[e], name) for e in ENGINES}
    for e, b in bodies.items():
        if b is None:
            bad.append(name + ': missing from ' + e.rsplit('/', 1)[1])
        elif bodies[ref] is not None and b != bodies[ref]:
            bad.append(name + ': ' + e.rsplit('/', 1)[1] + ' differs from '
                       + ref.rsplit('/', 1)[1])
if bad:
    print('\n'.join(bad))
    sys.exit(1)
PARITY
  ); then
    pass "engine parity shared refutation mandates identical in every engine"
  else
    fail "engine parity the engines have drifted:"; printf '%s\n' "$out" | sed 's/^/        /'
  fi
fi

# --------------------------------------------------------------------------
section "Skills"
# --------------------------------------------------------------------------
for d in plugin/skills/*/; do
  name=$(basename "$d")
  f="$d/SKILL.md"
  if [[ ! -f "$f" ]]; then fail "$name — no SKILL.md"; continue; fi

  if [[ "$(head -1 "$f")" != "---" ]]; then
    fail "$name — SKILL.md must open with '---' frontmatter"; continue
  fi
  fm_name=$(awk '/^---$/{n++; next} n==1 && /^name:/{sub(/^name:[[:space:]]*/, ""); print; exit}' "$f")
  if [[ -z "$fm_name" ]]; then fail "$name — frontmatter missing 'name'"
  elif [[ "$fm_name" != "$name" ]]; then fail "$name — frontmatter name '$fm_name' != directory '$name'"
  else pass "frontmatter $name"; fi

  # The description is the auto-activation trigger text — a skill without one
  # loads but never fires on its own.
  awk '/^---$/{n++; next} n==1 && /^description:/{found=1} END{exit !found}' "$f" \
    || fail "$name — frontmatter missing 'description' (the auto-trigger text)"

  # ...and it has a hard 1024-character cap. Nothing here measured it, and adding
  # trigger phrases for a new feature pushed one description to 1025 — over by a
  # single character, with no local signal. Folded scalars join their lines with
  # a space, so that is how the length is counted.
  # Handles BOTH forms: `description: text on one line` and a folded `>-` block.
  # An earlier version read only the folded form and reported 0 characters for
  # the three skills using the other -- a length check that measured nothing for
  # half the repo, which is the failure mode this suite keeps shipping.
  desclen=$(awk '
    /^---$/ { n++; if (n == 2) exit; next }
    n == 1 && /^description:/ {
      rest = $0; sub(/^description:[ \t]*/, "", rest)
      if (rest != "" && rest !~ /^[>|]/) { out = rest }
      indesc = 1; next
    }
    n == 1 && indesc && /^[^ \t]/ { indesc = 0 }
    n == 1 && indesc { gsub(/^[ \t]+|[ \t]+$/, ""); out = out (out == "" ? "" : " ") $0 }
    END { print length(out) }
  ' "$f")
  if [[ "$desclen" -gt 1024 ]]; then
    fail "$name — frontmatter description is $desclen characters, over the 1024 cap"
  else
    pass "description  $name, $desclen/1024 characters"
  fi

  # One plugin means one bin/, at plugin/, so a skill directory holding its own
  # is the old per-skill layout left behind — and it would not reach PATH.
  if [[ -d "$d/bin" ]]; then
    fail "$name — has its own bin/; scripts live in plugin/bin/ now"
  fi
  if [[ -d "$d/scripts" ]]; then
    fail "$name — has scripts/; bundled executables belong in bin/ to reach PATH"
  fi
  if [[ -d "$d/.claude-plugin" ]]; then
    fail "$name — has .claude-plugin/; there is one manifest, at the plugin root"
  fi
done

# Everything above reads the frontmatter with awk, which is not a YAML parser.
# An unquoted description containing ": " is invalid YAML, and one shipped: the
# name check, the description check, the length check, `claude plugin validate`
# and CI all passed it, and the only thing that caught it was a reviewer reading
# the diff. A skill whose frontmatter will not parse does not load at all, so
# this is the one property here worth more than its spelling.
#
# pyyaml is a real dependency and a missing one FAILS rather than warns, on the
# same reasoning as shellcheck: a machine that cannot parse the frontmatter
# should not report that the frontmatter is fine. YAML_OPTIONAL=1 skips it on
# purpose.
if python3 -c 'import yaml' 2>/dev/null; then
  if out=$(python3 - <<'YAML_PY' 2>&1
import glob, os, sys
import yaml
bad = []
measured = []
for path in sorted(glob.glob('plugin/skills/*/SKILL.md')):
    name = os.path.basename(os.path.dirname(path))
    lines = open(path).read().split('\n')
    # A fence is a whole line. Searching for the prefix '---' instead ended the
    # block at a line like `---extra: [unterminated`, which the loader reads as
    # content: the slice then held only the valid keys above it and parsed
    # cleanly, so a skill that cannot load was reported as fine. Line-exact also
    # makes a closing fence on the last line count, with or without a trailing
    # newline, since it is still a line equal to '---'.
    if lines[0] != '---':
        bad.append(f'{name}: does not open with a --- frontmatter block')
        continue
    end = next((i for i, line in enumerate(lines[1:], 1) if line == '---'), None)
    if end is None:
        bad.append(f'{name}: frontmatter block is never closed')
        continue
    # The newline before the closing fence stays: a folded scalar written `>`
    # rather than `>-` clips to a value ending in one, so dropping it measures a
    # character short. Over-counting by one can only fail early.
    block = '\n'.join(lines[1:end]) + '\n'
    try:
        fm = yaml.safe_load(block)
    except yaml.YAMLError as e:
        mark = getattr(e, 'problem_mark', None)
        where = f' at line {mark.line + 2}, column {mark.column + 1}' if mark else ''
        bad.append(f'{name}: frontmatter is not valid YAML{where} -- {getattr(e, "problem", e)}')
        continue
    if not isinstance(fm, dict):
        bad.append(f'{name}: frontmatter parses as {type(fm).__name__}, not a mapping')
        continue
    for key in ('name', 'description'):
        if key not in fm:
            bad.append(f'{name}: frontmatter has no {key}')
        elif not isinstance(fm[key], str):
            bad.append(f'{name}: frontmatter {key} parses as {type(fm[key]).__name__}, not a string')
    if isinstance(fm.get('name'), str) and fm['name'] != name:
        bad.append(f'{name}: frontmatter name is {fm["name"]!r}, not the directory name')
    desc = fm.get('description')
    if isinstance(desc, str):
        # The loader sees this value, not the awk reconstruction above, which
        # joins folded lines with a space where YAML may fold to a newline and
        # so reads a few characters long. Over-counting can only fail early.
        if len(desc) > 1024:
            bad.append(f'{name}: description parses to {len(desc)} characters, over the 1024 cap')
        else:
            measured.append(f'{name}, {len(desc)}/1024 as the loader parses it')
# Only the failures on a failing run: a refusal that opens with six passing
# measurements buries the one line that says what is wrong.
if bad:
    print('\n'.join(bad)); sys.exit(1)
print('\n'.join(measured))
YAML_PY
  ); then
    pass "frontmatter YAML parses for every skill:"; printf '%s\n' "$out" | sed 's/^/          /'
  else
    fail "frontmatter a SKILL.md will not load:"; printf '%s\n' "$out" | sed 's/^/        /'
  fi
elif [[ -n "${YAML_OPTIONAL:-}" ]]; then
  warn "frontmatter pyyaml not installed — YAML parse skipped (YAML_OPTIONAL is set)"
else
  fail "frontmatter pyyaml is not installed, so the frontmatter was never parsed"
  echo "        Install it:            python3 -m pip install pyyaml" >&2
  echo "        Or on Debian/Ubuntu:   sudo apt-get install -y python3-yaml" >&2
  echo "        Or skip deliberately:  YAML_OPTIONAL=1 scripts/validate.sh" >&2
fi

# CLAUDE.md promises every bundled script is self-documenting via `--help`. That
# was true of four of the eight: one rejected the flag as an unknown option, one
# read it as a bundled filename, one ignored it and walked on into environment
# validation, and pr_review_resolve_thread.sh passed it to `gh` as a thread node
# ID -- so asking a script for help made a live API call. None of it was
# catchable by reading the scripts, which is why this runs them.
#
# The ordering half matters as much as the output: help is answered before the
# dependency preflight, because a reader without `gh` installed is precisely the
# one asking what the script needs, and exiting 127 at them answers a different
# question. Static, because hiding one binary from PATH without also hiding `cat`
# is not something a portable test can arrange.
help_bad=""
for s in plugin/bin/*.sh; do
  [[ -e "$s" ]] || continue
  for flag in --help -h; do
    if out=$("$s" "$flag" 2>&1); then
      printf '%s' "$out" | grep -qi usage \
        || help_bad="$help_bad
  $s $flag exited 0 but printed no usage"
    else
      help_bad="$help_bad
  $s $flag exited $? instead of 0"
    fi
  done
  # The first CALL, not the function definition, so the `[a-z]` argument matters.
  pf=$(grep -nE '^[[:space:]]*require_cmd [a-z]' "$s" | head -1 | cut -d: -f1)
  hp=$(grep -nE '\(-h\|--help\)|-h\|--help\)' "$s" | head -1 | cut -d: -f1)
  if [[ -n "$pf" ]]; then
    if [[ -z "$hp" ]]; then
      help_bad="$help_bad
  $s answers --help nowhere, but preflights a dependency at line $pf"
    elif [[ "$hp" -gt "$pf" ]]; then
      help_bad="$help_bad
  $s answers --help at line $hp, after the preflight at line $pf"
    fi
  fi
done
if [[ -z "$help_bad" ]]; then
  pass "help        every bundled script answers --help and -h with usage, exit 0, before preflight"
else
  fail "help        a bundled script mishandles --help:"; printf '%s\n' "$help_bad" | sed '/^$/d'
fi

# bin/ is what Claude Code prepends to the Bash tool's PATH. A non-executable
# file there is invisible to every skill, which then falls back to prompting.
for s in plugin/bin/*.sh; do
  [[ -e "$s" ]] || continue
  [[ -x "$s" ]] && pass "executable  $s" || fail "not executable: $s"
done

# feature-planning records a plan's hash at Gate 2 and compares it later, and
# the command that computes it lives in SKILL.md as prose an agent copies. Run
# that exact text, so CI's macOS awk judges it too: ticking a box or rewriting
# the Status line must leave the hash alone, and an edit to the plan must not.
ph_file=plugin/skills/feature-planning/SKILL.md
ph_cmd=$(awk '/^ *```bash$/ { f = 1; b = ""; next }
              f && /^ *```$/ { if (b ~ /hash-object/) { printf "%s", b; exit } f = 0; next }
              f { sub(/^  /, ""); b = b $0 "\n" }' "$ph_file")
if [[ -z "$ph_cmd" ]]; then
  fail "plan hash   no bash block running git hash-object found in $ph_file"
else
  # An empty path would put the fixtures at the filesystem root: no set -e.
  ph_tmp=$(mktemp -d "${TMPDIR:-/tmp}/validate-planhash.XXXXXX") \
    || { echo "validate.sh: cannot create a temporary directory under ${TMPDIR:-/tmp}" >&2; exit 1; }
  mkdir -p "$ph_tmp/_plans"
  ph_cmd=${ph_cmd//<feature-name>/p}
  # pipefail, and the output kept only on success: when awk cannot read the plan,
  # git hash-object still prints the hash of empty input, every variant then
  # matches, and the invariance checks pass for nothing.
  ph_hash() {
    local out
    printf '%s' "$1" > "$ph_tmp/_plans/p-plan.md"
    out=$( cd "$ph_tmp" && bash -c "set -o pipefail; $ph_cmd" 2>/dev/null ) \
      && printf '%s' "$out" || printf FAILED
  }
  ph_fmt='# Plan: P\n\n## Summary\n%s\n\n## Implementation Plan\n\n### Phase 1: One\n%s\n\n## Status\n%s\n'
  ph_plan() {  # $1 = summary, $2 = the task lines, $3 = text under ## Status
    # shellcheck disable=SC2059  # the format is this check's own fixed template
    printf "$ph_fmt" "$1" "$2" "$3"
  }
  ph_tasks=$'- [ ] **P1.1** First\n  - [ ] **P1.2** Second'
  ph_bad=''
  ph_same() {  # $1 = what changed, $2 = the hash it must keep, rest = ph_plan args
    local why=$1 want=$2; shift 2
    [[ "$(ph_hash "$(ph_plan "$@")")" == "$want" ]] || ph_bad+="$why changed the hash"$'\n'
  }
  # Each task-list form is compared ticked against unticked: the forms differ
  # from each other, and only the tick is meant to be invisible.
  ph_tick() {  # $1 = the form, $2 = a task line unticked, $3 = the same line ticked
    ph_same "ticking $1" "$(ph_hash "$(ph_plan 'What it does.' "$2" '`Drafted`')")" \
      'What it does.' "$3" '`Drafted`'
  }
  ph_tick "a box" '- [ ] **P1.1** First' '- [x] **P1.1** First'
  ph_tick "a nested box with a capital X" '  - [ ] **P1.2** Second' '  - [X] **P1.2** Second'
  ph_tick "a tab-indented box" $'\t- [ ] **P1.2** Second' $'\t- [x] **P1.2** Second'
  ph_tick "a box with a tab after it" $'- [ ]\t**P1.1** First' $'- [x]\t**P1.1** First'
  ph_tick "a * item" '* [ ] **P1.1** First' '* [x] **P1.1** First'
  ph_tick "a + item" '+ [ ] **P1.1** First' '+ [x] **P1.1** First'
  ph_tick "a numbered item" '1. [ ] **P1.1** First' '1. [x] **P1.1** First'
  # A pattern broad enough to catch those must still leave content alone.
  [[ "$(ph_hash "$(ph_plan 'Set [ ] here.' "$ph_tasks" '`Drafted`')")" \
     != "$(ph_hash "$(ph_plan 'Set [x] here.' "$ph_tasks" '`Drafted`')")" ]] \
    || ph_bad+="a [x] inside a sentence was treated as a tick"$'\n'
  ph_base=$(ph_hash "$(ph_plan 'What it does.' "$ph_tasks" '`Drafted`')")
  ph_same "rewriting the Status line" "$ph_base" 'What it does.' "$ph_tasks" \
    '`Approved — in progress (2026-01-01, plan abc1234)`'
  # A blank line under the heading is itself content, so it gets its own base.
  ph_blank=$(ph_hash "$(ph_plan 'What it does.' "$ph_tasks" $'\n`Drafted`')")
  ph_same "rewriting a Status line that sits after a blank line" "$ph_blank" \
    'What it does.' "$ph_tasks" $'\n`Accepted — not yet implemented (2026-01-01, plan abc1234)`'
  [[ "$(ph_hash "$(ph_plan 'What it does, edited.' "$ph_tasks" '`Drafted`')")" != "$ph_base" ]] \
    || ph_bad+="an edit to the plan left the hash unchanged"$'\n'
  [[ -n "$ph_base" && "$ph_base" != FAILED ]] || ph_bad+="the command could not hash a plan"$'\n'
  rm -rf "$ph_tmp"
  [[ -z "$ph_bad" ]] \
    && pass "plan hash   feature-planning's command ignores ticks and Status, and sees an edit" \
    || { fail "plan hash   feature-planning's hash command misbehaves:"; printf '%s' "$ph_bad" | sed 's/^/        /'; }
fi

# --------------------------------------------------------------------------
section "Plugin manifests"
# --------------------------------------------------------------------------
for f in .claude-plugin/marketplace.json plugin/.claude-plugin/plugin.json; do
  if python3 -c "import json,sys; json.load(open('$f'))" 2>/dev/null; then
    pass "valid JSON  $f"
  else
    fail "invalid JSON $f"
  fi
done

# A marketplace entry whose name disagrees with the manifest it points at
# installs under one identifier and is offered under another, so `/plugin
# install <name>@lunar-skills` resolves to nothing.
#
# The second half is reachability. Claude Code discovers skills at
# `<plugin root>/skills/*/SKILL.md` and nowhere else, so a SKILL.md parked
# anywhere else in the repo is tracked, reviewed, and never loaded — the
# failure reads as "I added the skill and it does not show up". Comparing
# against `git ls-files` also catches the reverse: a skill that exists only in
# the working tree ships in nobody's install.
if out=$(python3 - <<'PY' 2>&1
import glob, json, os, subprocess, sys

def norm(p):
    return os.path.normpath(p)

bad = []
mp = json.load(open('.claude-plugin/marketplace.json'))
shipped = set()
for entry in mp.get('plugins', []):
    name, src = entry.get('name'), entry.get('source')
    if not isinstance(src, str):
        bad.append(f'{name}: source is not a relative path'); continue
    d = norm(src)
    if not os.path.isdir(d):
        bad.append(f'{name}: source {src} is not a directory'); continue
    man = os.path.join(d, '.claude-plugin', 'plugin.json')
    if not os.path.isfile(man):
        bad.append(f'{name}: {d} has no .claude-plugin/plugin.json'); continue
    pn = json.load(open(man)).get('name')
    if pn != name:
        bad.append(f'{name}: plugin.json name is {pn!r}')
    shipped.update(norm(p) for p in glob.glob(os.path.join(d, 'skills', '*', 'SKILL.md')))

p = subprocess.run(('git', 'ls-files', '*SKILL.md'), capture_output=True, text=True)
if p.returncode != 0:
    bad.append(f'could not list tracked SKILL.md files: {p.stderr.strip()}')
else:
    tracked = {norm(line) for line in p.stdout.split('\n') if line}
    for f in sorted(tracked - shipped):
        bad.append(f'{f}: tracked but outside every plugin root — it will not load')
    for f in sorted(shipped - tracked):
        bad.append(f'{f}: under a plugin root but not tracked — it will not ship')

if bad:
    print('\n'.join(bad)); sys.exit(1)
PY
); then
  pass "marketplace every entry resolves, names agree, every skill reachable"
else
  fail "marketplace manifest inconsistency:"; printf '%s\n' "$out" | sed 's/^/        /'
fi

# What a user receives is exactly the plugin root, so the plugin root must hold
# nothing but tracked files. An install from a local `directory` marketplace is a
# filesystem copy of that directory: it skips `.git` and respects neither
# `.gitignore` nor `.git/info/exclude`, so an untracked scratch directory sitting
# inside it is copied into the plugin cache verbatim. That is measured, not
# theoretical -- a local `_tasks/` and a gitignored `.claude/` both shipped that
# way while the plugin root was the whole repository.
#
# Nesting the payload under plugin/ is what keeps them out; this check is what
# keeps the nesting honest, and it fails at commit time rather than after an
# install.
if out=$(python3 - <<'PAYLOAD_PY' 2>&1
import os, subprocess, sys

p = subprocess.run(('git', 'ls-files', '-z', '--', 'plugin'),
                   capture_output=True, text=True)
if p.returncode != 0:
    print(f'could not list tracked files under plugin/: {p.stderr.strip()}')
    sys.exit(1)
tracked = {f for f in p.stdout.split(chr(0)) if f}

# A comparison of two empty sets passes while asserting nothing, so say the
# payload cannot be empty rather than letting that read as success.
if not tracked:
    print('no tracked files under plugin/ -- the payload cannot be empty')
    sys.exit(1)

on_disk = set()
for root, dirs, files in os.walk('plugin'):
    for f in files:
        on_disk.add(os.path.join(root, f))

untracked = sorted(on_disk - tracked)
if untracked:
    print('these would be copied into every local install:')
    print(chr(10).join('  ' + f for f in untracked))
    sys.exit(1)
PAYLOAD_PY
); then
  pass "payload     plugin/ holds only tracked files ($(git ls-files -- plugin | wc -l | tr -d ' ') of them)"
else
  fail "payload     plugin/ holds untracked files:"; printf '%s\n' "$out" | sed 's/^/        /'
  printf '        %s\n' "A local 'directory' marketplace copies the plugin root verbatim," \
    "ignoring .gitignore and .git/info/exclude. Move these outside plugin/."
fi

# The plugin is redistributed on its own, so it carries its own licence text.
# Byte-identical to the root copy, or one of the two misstates the terms.
if [[ ! -f plugin/LICENSE ]]; then
  fail "licence     plugin/LICENSE is missing — the shipped artifact carries no terms"
elif cmp -s LICENSE plugin/LICENSE; then
  pass "licence     plugin/LICENSE matches the repository LICENSE"
else
  fail "licence     plugin/LICENSE differs from the repository LICENSE"
fi

# A plugin whose files changed since the last release but whose version did not
# is invisible to everyone who already installed it: marketplace clients offer an
# update only when `version` changes. Nothing else surfaces that, so it is a
# check rather than a convention. See docs/RELEASING.md.
#
# Scoped to `plugin/`, which is exactly what a user receives -- the config
# templates included, since they ship inside it. Everything else in the
# repository — `docs/`, `scripts/`, the README — is outside the plugin root and
# reaches nobody through an update, so requiring a version bump for a typo in a
# methodology doc would train the bump into a reflex, which is how it stops
# being a signal.
# The baseline is the highest v<number> tag in the REPOSITORY, not the nearest
# one reachable from HEAD. `git describe` walks ancestry, so on a branch cut
# before the tag — or with the release tag on a sibling — it reports an older tag
# or none at all, and "none" reads as "nothing released yet" and passes. The glob
# is v[0-9]* rather than v*, or a tag like `vendor-snapshot` becomes the baseline.
last_tag=$(git tag --list 'v[0-9]*' --sort=-v:refname 2>/dev/null | head -1 || true)
case "${SKIP_VERSION_CHECK:-}" in 1|true|yes|TRUE|YES) skip_versions=true ;; *) skip_versions=false ;; esac

if [[ "$skip_versions" == true ]]; then
  warn "versions    bump check bypassed (SKIP_VERSION_CHECK)"
elif [[ -z "$last_tag" ]]; then
  # A shallow or --no-tags clone has tags upstream but none locally, which is
  # indistinguishable from "nothing released" unless we say so. CI sets
  # fetch-depth: 0 precisely to avoid this.
  if [[ "$(git rev-parse --is-shallow-repository 2>/dev/null || echo unknown)" != "false" ]]; then
    fail "versions    no tags available locally (shallow clone?) — the bump check cannot run"
    printf '        %s\n' "Give actions/checkout 'fetch-depth: 0', run 'git fetch --tags'," \
      "or set SKIP_VERSION_CHECK=1 to bypass deliberately."
  else
    warn "versions    no v<number> tag yet — nothing released, so no bump is required"
  fi
elif out=$(LAST_TAG="$last_tag" python3 - <<'PY' 2>&1
import json, os, re, subprocess, sys

tag = os.environ['LAST_TAG']
SEMVER = re.compile(r'^(\d+)\.(\d+)\.(\d+)(?:[-+].*)?$')

def git(*a):
    """Returns (ok, stdout). Never raises: a git failure must be reported, not
    silently treated as 'this plugin is new and therefore exempt'."""
    p = subprocess.run(('git',) + a, capture_output=True, text=True)
    return p.returncode == 0, p.stdout

def parsed(raw, where):
    try:
        v = json.loads(raw).get('version')
    except Exception as e:
        return None, f'{where}: manifest is not valid JSON ({e})'
    if v is None:
        return None, f'{where}: manifest has no "version" field'
    if not SEMVER.match(str(v)):
        return None, f'{where}: version {v!r} is not X.Y.Z'
    return str(v), None

MAN = 'plugin/.claude-plugin/plugin.json'
PAYLOAD = ('plugin',)

bad = []
# Compare the tag against the INDEX: that is exactly what the commit will
# contain. Comparing to HEAD hides a staged change from the pre-commit hook;
# comparing to the working tree makes unrelated dirty state block a commit that
# does not touch the payload.
unchanged, _ = git('diff', '--cached', '--quiet', tag, '--', *PAYLOAD)
if unchanged:
    sys.exit(0)

existed, old_raw = git('cat-file', '-p', f'{tag}:{MAN}')
if not existed:
    # Genuinely absent at the tag => the plugin is new and needs no bump. This
    # is the one exemption, and it is granted only on an explicit "the path is
    # not in the tag's tree", never on an unexplained read failure.
    #
    # ls-tree rather than a second cat-file: `-e` asks the same question `-p`
    # just failed, so it failed for every reason `-p` did and the exemption was
    # unconditional. ls-tree separates the three cases -- exit 0 with no output
    # (absent), exit 0 with a row (present, so the read itself failed), and
    # non-zero (git could not answer).
    ok_ls, listing = git('ls-tree', tag, '--', MAN)
    if not ok_ls:
        bad.append(f'payload changed, and {tag} could not be read')
    elif listing.strip():
        bad.append(f'payload changed, and {MAN} exists at {tag} but is unreadable')
else:
    was, err = parsed(old_raw, f'{tag}')
    if err:
        bad.append(err)
    else:
        # Index only — never fall back to the working tree. Falling back let a
        # commit that STAGES A DELETION of the manifest pass, because the
        # on-disk copy still carried a bumped version. A manifest absent from
        # the index is absent from the commit, and a plugin without one cannot
        # be installed.
        ok_now, now_raw = git('show', f':{MAN}')
        if not ok_now:
            bad.append(f'payload changed, but {MAN} is not in the index '
                       '(staged for deletion, or never added?)')
        else:
            now, err = parsed(now_raw, MAN)
            if err:
                bad.append(err)
            elif (tuple(map(int, SEMVER.match(now).groups()))
                  <= tuple(map(int, SEMVER.match(was).groups()))):
                rel = 'is still' if now == was else f'went BACKWARDS from {was} to'
                bad.append(f'plugin/ changed since {tag} '
                           f'but version {rel} {now}')

if bad:
    print('\n'.join(bad)); sys.exit(1)
PY
); then
  pass "versions    plugin version is ahead of $last_tag, or nothing shipped changed"
else
  fail "versions    the plugin changed since $last_tag without a valid bump:"
  printf '%s\n' "$out" | sed 's/^/        /'
  printf '        %s\n' "Users who installed it will never be offered the update." \
    "Bump the version in plugin/.claude-plugin/plugin.json and add a" \
    "CHANGELOG.md entry under Unreleased. See docs/RELEASING.md."
fi

# The authoritative check, when the CLI is on hand. CI has no Claude Code, so
# the python checks above stand alone there.
if command -v claude >/dev/null 2>&1; then
  if out=$(claude plugin validate ./plugin 2>&1); then pass "plugin validate ./plugin"
  else fail "plugin validate ./plugin"; printf '%s\n' "$out" | sed 's/^/        /'; fi
else
  warn "claude CLI not installed — 'claude plugin validate' skipped"
fi

# --------------------------------------------------------------------------
section "Config templates"
# --------------------------------------------------------------------------
for cfg in plugin/install/user/settings.json \
           plugin/install/user/settings.optional.json \
           plugin/install/project/settings.json; do
  if python3 -c "import json,sys; json.load(open('$cfg'))" 2>/dev/null; then
    pass "valid JSON  $cfg"
  else
    fail "invalid JSON $cfg"
  fi
done

# The optional template is preference, and the permission template's claim to
# cover this toolkit and nothing else is only checkable while preference cannot
# grant anything. A permissions key here would move rules out of the one file
# the allowlist check below reads.
if python3 -c "import json; cfg = json.load(open('plugin/install/user/settings.optional.json')); raise SystemExit(1 if 'permissions' in cfg else 0)" 2>/dev/null; then
  pass "optional    settings.optional.json grants nothing"
else
  fail "optional    settings.optional.json carries a permissions key — rules belong in plugin/install/user/settings.json, which is the file the allowlist check reads"
fi

# lunar_install.sh models permissions as exactly these three lists. Claude Code
# also accepts defaultMode, additionalDirectories and disableBypassPermissionsMode
# there, and the project template's own _comment discusses defaultMode — so one
# arriving in the user template is a live possibility rather than a hypothetical.
# It would not merge: a fresh install copies the block verbatim and then fails its
# own verification as a self-reported defect, while an existing file silently never
# receives the key and the run still exits 0.
#
# The buckets must also be disjoint. The collision report is built from the user's
# file alone, so a rule listed twice in the TEMPLATE is planned into both lists,
# inserted into both, and precedence quietly decides — the exact outcome the
# collision machinery exists to prevent, and invisible to the merge's own check,
# which compares each bucket against old-plus-planned independently.
if TEMPLATE_PROBLEM=$(python3 - plugin/install/user/settings.json <<'PY'
import json
import sys

perms = json.load(open(sys.argv[1])).get('permissions', {})
buckets = ('allow', 'ask', 'deny')
extra = [k for k in perms if k not in buckets]
if extra:
    print('carries %s in permissions, which lunar_install.sh does not merge'
          % ', '.join(sorted(extra)))
    raise SystemExit(1)
for b in buckets:
    rules = perms.get(b, [])
    # Before the disjointness loop, which is set() arithmetic: a string bucket
    # would pass it as a set of characters, and the merge then plans one rule
    # per character. Its own verification refuses that, but it refuses it as a
    # defect in itself -- a broken template should fail here, not reach a user
    # as a bug report against the script.
    if not isinstance(rules, list):
        print('has a %s that is %s, not a list' % (b, type(rules).__name__))
        raise SystemExit(1)
    bad = [r for r in rules if not isinstance(r, str)]
    if bad:
        print('has %d non-string entry/entries in %s' % (len(bad), b))
        raise SystemExit(1)
for i, a in enumerate(buckets):
    for b in buckets[i + 1:]:
        both = sorted(set(perms.get(a, [])) & set(perms.get(b, [])))
        if both:
            print('lists %s in both %s and %s' % (', '.join(both), a, b))
            raise SystemExit(1)
PY
); then
  pass "template    permissions holds only allow/ask/deny, each a list of strings, none shared"
else
  fail "template    plugin/install/user/settings.json $TEMPLATE_PROBLEM"
fi

# plugin/install/project/settings.json restates the user template's ask and deny rules,
# because it is checked in where the user file is not: on a clone where nobody
# merged the user file it is the whole policy, and it grants Read, Edit and Write
# wholesale. A rule added to the user file and not there is a rule that clone
# does not have, and the drift is invisible in either file on its own. The
# direction is one-way -- the project template adds stack rules of its own.
if out=$(python3 - <<'PY' 2>&1
import json, sys
user = json.load(open('plugin/install/user/settings.json'))['permissions']
proj = json.load(open('plugin/install/project/settings.json'))['permissions']
bad = []
for bucket in ('ask', 'deny'):
    have = set(proj.get(bucket, []))
    for rule in user.get(bucket, []):
        if rule not in have:
            bad.append(f'{bucket}: {rule} is in the user template, not in the project one')
if bad:
    print('\n'.join(bad)); sys.exit(1)
PY
); then
  pass "templates   the project template restates every user ask/deny rule"
else
  fail "templates   project template has fallen behind the user template:"
  printf '%s\n' "$out" | sed 's/^/        /'
fi

# The allowlist approves skill scripts by bare name, because bin/ is on the
# Bash tool's PATH. Every such rule must name a script that actually ships, and
# every shipped script must have a rule — a missing rule is a silent prompt.
# (A path-shaped rule was how the 'langfus' typo shipped unnoticed; the bare
# form moves the same failure here.)
if out=$(python3 - <<'PY' 2>&1
import glob, json, os, re, sys
bad = []
try:
    cfg = json.load(open('plugin/install/user/settings.json'))
except Exception as e:
    print(f'could not parse settings.json: {e}'); sys.exit(1)
shipped = {os.path.basename(p) for p in glob.glob('plugin/bin/*.sh')}
# Scripts that ship WITHOUT a rule on purpose. The invariant exists so a script
# does not prompt because someone forgot a rule; a deliberate absence, named
# with its reason, serves that purpose and stays visible in review.
# Anything not ruled AND not declared still fails.
#
# The declaration lives in the script's own header, as `# lunar:unruled <why>`,
# because lunar_doctor.sh reports the same thing to a user and ships without
# this file beside it. One source of truth; a list here would drift silently.
deliberately_unruled = set()
for path in glob.glob('plugin/bin/*.sh'):
    with open(path) as fh:
        for line in fh:
            if not line.startswith('#'):
                break
            if line.startswith('# lunar:unruled'):
                deliberately_unruled.add(os.path.basename(path))
                break
ruled = set()
for rule in cfg.get('permissions', {}).get('allow', []):
    m = re.fullmatch(r'Bash\(([A-Za-z0-9_.-]+\.sh):\*\)', rule)
    if m:
        ruled.add(m.group(1))
    elif re.search(r'Bash\([^)]*/[A-Za-z0-9_.-]+\.sh', rule):
        # A rule is a text match on the command string, and every SKILL.md
        # invokes by bare name, so a path-shaped rule approves a spelling that
        # never occurs and the call prompts anyway.
        bad.append(f'path-shaped skill rule will not match a bare-name call: {rule}')
for name in sorted(ruled - shipped):
    bad.append(f'rule approves {name}, which the plugin does not ship')
for name in sorted(shipped - ruled - deliberately_unruled):
    bad.append(f'{name} ships but has no allowlist rule — it will prompt')
for name in sorted(ruled & deliberately_unruled):
    bad.append(f'{name} is listed as deliberately unruled but a rule approves it anyway')
if bad:
    print('\n'.join(bad)); sys.exit(1)
PY
); then
  pass "allowlist   bare-name rules and shipped scripts agree"
else
  fail "allowlist   inconsistent with the shipped scripts:"; printf '%s\n' "$out" | sed 's/^/        /'
fi

# gh_tasks_need_value refuses a value that is one of the script's own options,
# which it can only do from the GH_TASKS_FLAGS list each script declares. A list
# that falls behind its own case statement re-opens the swallow for the option it
# omits, silently and only for that one flag. The guard is asserted on the
# property rather than on an assignment shape: an arm that reads $2 at all must
# call it. A shape-matching regex passed a canary that restored the old spelling
# while missing the regression that would actually be written.
if out=$(python3 - <<'FLAGS_PY' 2>&1
import glob, re, sys
bad = []
for path in sorted(glob.glob('plugin/bin/gh_tasks_*.sh')):
    src = open(path).read()
    loop = re.search(r'^while \[\[ \$# -gt 0 \]\]; do\n(.*?)^done', src, re.M | re.S)
    if not loop:
        continue
    body = loop.group(1)
    arms = set(re.findall(r'^\s*\((--[a-z-]+)\)', body, re.M))
    m = re.search(r'^GH_TASKS_FLAGS="([^"]*)"', src, re.M)
    if not m:
        bad.append(f'{path}: parses options but declares no GH_TASKS_FLAGS')
        continue
    declared = set(m.group(1).split())
    for f in sorted(arms - declared):
        bad.append(f'{path}: {f} is accepted but missing from GH_TASKS_FLAGS')
    for f in sorted(declared - arms):
        bad.append(f'{path}: GH_TASKS_FLAGS names {f}, which the case statement does not accept')
    for line in body.split('\n'):
        arm = re.match(r'^\s*\((--[a-z-]+)\)', line)
        if not arm:
            continue
        if re.search(r'\$\{?2\b', line) and 'gh_tasks_need_value' not in line:
            bad.append(f'{path}: {arm.group(1)} reads $2 without gh_tasks_need_value')
if bad:
    print('\n'.join(bad)); sys.exit(1)
FLAGS_PY
); then
  pass "option flags  every value-taking option is guarded and declared"
else
  fail "option flags  a script's GH_TASKS_FLAGS disagrees with its own options:"; printf '%s\n' "$out" | sed 's/^/        /'
fi

# gh_tasks_milestone_pick decides which milestone a name means. GitHub allows
# two titles that differ only in case, so a wrong pick sets a real issue's
# milestone silently; the rule is asserted here on fixed lines.
ms_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  pick() {
    local r rc=0
    r="$(gh_tasks_milestone_pick "$1" "$2" o/r 2>/dev/null)" || rc=$?
    printf '%s %s\n' "$rc" "${r%%$'\t'*}"
  }
  L=$'MILESTONESTOTAL\t4\nMILESTONE\tM1\tOPEN\tRelease A\nMILESTONE\tM2\tOPEN\trelease a\nMILESTONE\tM3\tCLOSED\tShipped\nMILESTONE\tM4\tOPEN\ta\\b'
  pick "$L" "Release A"; pick "$L" "release a"; pick "$L" "RELEASE A"
  pick "$L" "shipped"; pick "$L" "Nope"; pick "$L" 'a\b'
  L=$'MILESTONESTOTAL\t150\nMILESTONE\tM9\tOPEN\tAlpha'
  pick "$L" "alpha"; pick "$L" "Alpha"
  # awk compares two number-shaped strings as numbers, so 1.1 would equal 1.10.
  L=$'MILESTONESTOTAL\t1\nMILESTONE\tM5\tOPEN\t1.10'
  pick "$L" "1.1"; pick "$L" "1.10"
)"
ms_want=$'0 M1\n0 M2\n1 \n0 M3\n2 \n0 M4\n1 \n0 M9\n2 \n0 M5'
if [[ "$ms_got" == "$ms_want" ]]; then
  pass "milestones  exact before case-folded; a tie, an unread page and no match refuse"
else
  fail "milestones  gh_tasks_milestone_pick chose wrongly (rc id, one per case):"
  diff <(printf '%s\n' "$ms_want") <(printf '%s\n' "$ms_got") | sed 's/^/        /'
fi

# gh_tasks_write_guard is the one thing between a write and the world, so each
# visibility case is asserted: a field on a private board needs no --public-ok
# however public the repository, while anything written to the issue does.
guard_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  g() { ( gh_tasks_write_guard "$@" "board 1 under o" ) >/dev/null 2>&1; printf '%s ' "$?"; }
  #  declared     vis     repo board-public issue field ok
  g unspecified PUBLIC  o/r false 0 1 0   # field, public repo, private board
  g unspecified PUBLIC  o/r false 1 0 0   # note on a public repo
  g unspecified PUBLIC  o/r false 1 1 1   # both, with --public-ok
  g unspecified PRIVATE o/r true  0 1 0   # field on a public board
  g unspecified PRIVATE o/r true  0 1 1   # same, with --public-ok
  g private     PUBLIC  o/r false 0 1 0   # declared private, really public
  g unspecified PRIVATE o/r false 1 1 0   # private everywhere
)"
if [[ "$guard_got" == "0 78 0 78 0 78 0 " ]]; then
  pass "write guard  a field is as public as the board, an issue write as its repository"
else
  fail "write guard  gh_tasks_write_guard decided wrongly; exits were: $guard_got"
  echo "        expected: 0 78 0 78 0 78 0"
fi

# A Status change that can close the issue has to say so even when the guard
# refuses it, or a dry run that refuses hides the close. The line is printed
# ahead of either visibility refusal, and not when --public-ok lets the write
# through, when nothing refuses, or when a declaration refuses for its own
# reason.
cause_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  c() {
    local e
    e="$( ( gh_tasks_write_guard "$@" "board 1 under o" "WHY" ) 2>&1 >/dev/null )"
    case "$e" in (WHY*) printf 'y' ;; (*) printf 'n' ;; esac
  }
  c unspecified PUBLIC  o/r false 1 1 0   # refused on the repository
  c unspecified PUBLIC  o/r false 1 1 1   # let through by --public-ok
  c unspecified PRIVATE o/r false 1 1 0   # nothing refuses
  c private     PUBLIC  o/r false 1 1 0   # refused for the declaration
  c unspecified PRIVATE o/r true  1 1 0   # refused on the board
  c public      PRIVATE o/r true  1 1 0   # refused for the declaration
)"
if [[ "$cause_got" == "ynnnyn" ]]; then
  pass "refusal cause  a refused change that can close the issue still says so"
else
  fail "refusal cause  gh_tasks_write_guard printed its line wrongly: got '$cause_got', want 'ynnnyn'"
fi

# A board's Auto-close workflow turns a Status change into a close, which is as
# public as the issue, so that change must count as writing to the issue. An
# answer the workflow lookup could not give counts the same way.
iw_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  #               direct status autoclose state
  gh_tasks_issue_write 1 0 false OPEN;  gh_tasks_issue_write 0 1 false OPEN
  gh_tasks_issue_write 0 1 true OPEN;   gh_tasks_issue_write 0 1 unknown OPEN
  gh_tasks_issue_write 0 0 true OPEN
  # A closed issue cannot be closed again, so its Status is board data alone.
  gh_tasks_issue_write 0 1 true CLOSED; gh_tasks_issue_write 1 0 false CLOSED
  gh_tasks_issue_write 0 1 unreadable OPEN
)"
if [[ "$(printf '%s' "$iw_got" | tr -d '\n')" == "10110011" ]]; then
  pass "auto-close   a Status change on an open issue, on a board that may close it, counts as an issue write"
else
  fail "auto-close   gh_tasks_issue_write decided wrongly: $(printf '%s' "$iw_got" | tr '\n' ' ')(want 1 0 1 1 0 0 1 1)"
fi

# Reading the workflows must fail closed. An empty list, a list without the
# named entry, and a failed read all leave whether it is on unknown, which the
# guards treat as on; only an entry that is listed and off reads as false.
ap_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  W=$'WORKFLOW\ttrue\tItem closed'
  gh_tasks_workflow_pick "" "auto-close issue"
  gh_tasks_workflow_pick "$W" "auto-close issue"
  gh_tasks_workflow_pick "$W"$'\nWORKFLOW\tfalse\tAuto-close issue' "auto-close issue"
  gh_tasks_workflow_pick "$W"$'\nWORKFLOW\ttrue\tAuto-close issue' "auto-close issue"
  gh_tasks_workflow_pick $'WORKFLOW\ttrue\tAuto-close issue (copy)' "auto-close issue"
  # The name asked for picks the entry, so one list answers both questions.
  gh_tasks_workflow_pick "$W"$'\nWORKFLOW\tfalse\tAuto-close issue' "item closed"
  gh_tasks_workflow_pick $'WORKFLOW\tfalse\tItem closed\nWORKFLOW\ttrue\tAuto-close issue' "item closed"
  # A read that fails is its own answer, so the message can say a retry may help.
  gh_tasks_api() { return 1; }
  gh_tasks_board_autocloses o 1; echo
  gh_tasks_board_workflow o 1 "item closed"; echo
  # A read that works ends in a newline printed by the pick.
  gh_tasks_api() { printf 'WORKFLOW\ttrue\tAuto-close issue\nWORKFLOW\tfalse\tItem closed\n'; }
  gh_tasks_board_autocloses o 1
  gh_tasks_board_workflow o 1 "item closed"
)"
ap_want="unknown unknown false true unknown true false unreadable unreadable true false"
if [[ "$(printf '%s' "$ap_got" | tr '\n' ' ')" == "$ap_want" ]]; then
  pass "workflows    only a listed, switched-off workflow reads as off, matched by its name"
else
  fail "workflows    gh_tasks_workflow_pick decided wrongly: '$(printf '%s' "$ap_got" | tr '\n' ' ')' (want '$ap_want')"
fi

# gh_tasks_await_close stops at the first CLOSED, and otherwise reports what the
# last of its five reads saw, so a failed last read reads as unknown even after
# an OPEN. sleep is stubbed so the cases cost nothing; `n` counts the reads.
aw_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  sleep() { :; }
  aw() {
    local f
    f="$(mktemp "${TMPDIR:-/tmp}/validate-await.XXXXXX")"
    AW_FILE="$f" AW_PLAN="$1"
    gh_tasks_api() {
      local n
      n=$(( $(wc -l < "$AW_FILE") + 1 ))
      echo x >> "$AW_FILE"
      case "$(printf '%s' "$AW_PLAN" | cut -c"$n")" in
        (c) printf 'CLOSED' ;;
        (o) printf 'OPEN' ;;
        (*) return 1 ;;
      esac
    }
    printf '%s:%s ' "$(gh_tasks_await_close o/r 7)" "$(wc -l < "$f" | tr -d ' ')"
    rm -f "$f"
  }
  aw oc      # closes on the second read
  aw ooooo   # stays open
  aw fffff   # every read fails
  aw oooof   # the last read fails
  aw c       # closes at once
)"
if [[ "$aw_got" == "CLOSED:2 OPEN:5 :5 :5 CLOSED:1 " ]]; then
  pass "await close  stops at the first CLOSED, else reports the last of five reads"
else
  fail "await close  gh_tasks_await_close answered wrongly: '$aw_got' (want 'CLOSED:2 OPEN:5 :5 :5 CLOSED:1 ')"
fi

# A placeholder gh_tasks_expand leaves in a query is sent to GitHub as written,
# which rejects the whole query, and no stub reads the query text to notice.
ex_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  for q in "$GH_TASKS_BOARD_QUERY" "$GH_TASKS_ITEM_JQ" "$GH_TASKS_RESOLVE_QUERY"; do
    { gh_tasks_expand "$q"; gh_tasks_expand "$q" nostatus; } | grep -oE '__[A-Z]+__' || true
  done
)"
if [[ -z "$ex_got" ]]; then
  pass "expand       every placeholder in the lib's queries is filled"
else
  fail "expand       gh_tasks_expand left placeholders: $(printf '%s' "$ex_got" | sort -u | tr '\n' ' ')"
fi

# A name holding a backslash must match itself. awk reads escapes in a -v value,
# so a matcher passing the name that way compares a different string.
bs_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  R=$'FIELD\tTEXT\tF1\tdir\\name\nFIELD\tTEXT\tF2\t1.10\nOPTION\tF1\tO1\tC:\\temp\nOPTION\tF1\tO2\t1.10\nOPTION\tF1\tO3\t1.1\nLABEL\tL1\tneeds\\triage\nLABEL\tL2\t1.10\nLABEL\tL3\t1.1'
  printf '%s|' "$(gh_tasks_field_id "$R" 'dir\name' 2>/dev/null | cut -f1)"
  printf '%s|' "$(gh_tasks_option_id "$R" F1 'C:\temp' Field 2>/dev/null | cut -f1)"
  printf '%s|' "$(gh_tasks_label_id "$R" 'needs\triage' o/r 2>/dev/null | cut -f1)"
  # awk compares two number-shaped strings as numbers, so 1.1 would equal 1.10:
  # a field finds no match, and an option or a label finds two, or the first.
  printf '%s|' "$(gh_tasks_field_id "$R" '1.1' 2>/dev/null | cut -f1)"
  printf '%s|' "$(gh_tasks_field_id "$R" '1.10' 2>/dev/null | cut -f1)"
  printf '%s|' "$(gh_tasks_option_id "$R" F1 '1.1' Field 2>/dev/null | cut -f1)"
  printf '%s' "$(gh_tasks_label_id "$R" '1.1' o/r 2>/dev/null | cut -f1)"
)"
if [[ "$bs_got" == "F1|O1|L1||F2|O3|L3" ]]; then
  pass "backslash   names holding a backslash, or shaped like a number, match only themselves"
else
  fail "backslash   a matcher altered a name before comparing it: got '$bs_got', want 'F1|O1|L1||F2|O3|L3'"
fi

# A date is checked against the calendar before anything is written. The shape
# alone lets 2026-06-31 through, to fail at GitHub after earlier writes landed.
date_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  for d in 2026-06-31 2026-02-29 2024-02-29 1900-02-29 2000-02-29 2026-13-01 2026-08-09; do
    ( gh_tasks_field_value "" F1 DATE Due "$d" ) >/dev/null 2>&1 && printf 'y' || printf 'n'
  done
)"
if [[ "$date_got" == "nnynyny" ]]; then
  pass "dates       a date has to exist on the calendar, leap years included"
else
  fail "dates       gh_tasks_field_value judged dates wrongly: got '$date_got', want 'nnynyny'"
fi

# gh_tasks_option_taken decides whether a field already has an option, ignoring
# case. A miss adds a second bucket a case apart from the first; a false hit
# refuses a real new one. Another field's options must not count.
ot_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  L=$'OPTION\tF1\tO1\tRelease A\nOPTION\tF1\tO2\t1.10\nOPTION\tF1\tO3\tC:\\temp\nOPTION\tF2\tO4\tOther'
  t() { local r rc=0; r="$(gh_tasks_option_taken "$L" "$1" "$2")" || rc=$?; printf '%s:%s|' "$rc" "$r"; }
  t F1 'release a'; t F1 '1.1'; t F1 'c:\TEMP'; t F1 'other'; t F2 'OTHER'; t F1 'New'
)"
ot_want='0:Release A|1:|0:C:\temp|1:|0:Other|1:|'
if [[ "$ot_got" == "$ot_want" ]]; then
  pass "option taken  an existing option is found ignoring case, on its own field only"
else
  fail "option taken  gh_tasks_option_taken decided wrongly: got '$ot_got', want '$ot_want'"
fi

# The request that adds an option replaces the field's whole list, so it must
# carry every existing option of that field exactly as read, ids included, in
# order, with the new one last and its text escaped. An option sent without its
# id is deleted, and every item holding it loses that value.
ob_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  L=$'FIELDNODE\tF1\nOPTION\tF1\tO1\tRelease A\nOPTJSON\tF1\tO1\t{"id":"O1","name":"Release A","color":"GRAY","description":""}\nOPTJSON\tF2\tO9\t{"id":"O9","name":"Other","color":"RED","description":""}\nOPTJSON\tF1\tO2\t{"id":"O2","name":"a\\tb","color":"PINK","description":"kept \\"as is\\""}'
  gh_tasks_option_body F1 "$L" 'say "hi" \ there' BLUE $'two\nlines' | python3 -c '
import json, sys
b = json.load(sys.stdin)
q, v = b["query"], b["variables"]
want = [
    {"id": "O1", "name": "Release A", "color": "GRAY", "description": ""},
    {"id": "O2", "name": "a\tb", "color": "PINK", "description": "kept \"as is\""},
    {"name": "say \"hi\" \\ there", "color": "BLUE", "description": "two\nlines"},
]
problems = []
if v.get("f") != "F1": problems.append("field id %r" % v.get("f"))
if v.get("o") != want: problems.append("options %r" % v.get("o"))
if "updateProjectV2Field" not in q or "[ProjectV2SingleSelectFieldOptionInput!]!" not in q:
    problems.append("query does not take the option list")
print("; ".join(problems) or "ok")
' 2>&1
)"
if [[ "$ob_got" == "ok" ]]; then
  pass "option body  every existing option is resent as read, ids included, the new one last"
else
  fail "option body  gh_tasks_option_body built the wrong request: $ob_got"
fi

# After the change, the list GitHub returns is compared with the one read
# before. A lost option means items have lost their value, so it must be
# reported, as must a rename (1.1 to 1.10 must not read as unchanged), given
# as two lines so each name ends its own, and an option whose colour or
# description changed. The fifth case has identical
# records, so the sixth's CHANGED comes from the difference, not from the
# records being there at all.
oc_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  c() {
    local r rc=0
    r="$(gh_tasks_option_check F1 "$1" "$2")" || rc=$?
    printf '%s %s|' "$rc" "$(printf '%s\n' "$r" | cut -f1 | paste -sd' ' -)"
  }
  B=$'OPTION\tF1\tO1\ta\nOPTION\tF1\tO2\tb\nOPTION\tF2\tO8\tz'
  c "$B" $'OPTION\tF1\tO1\ta\nOPTION\tF1\tO2\tb\nOPTION\tF1\tO3\tc'
  c "$B" $'OPTION\tF1\tO1\ta\nOPTION\tF1\tO3\tc'
  c $'OPTION\tF1\tO1\t1.1' $'OPTION\tF1\tO1\t1.10\nOPTION\tF1\tO2\tx'
  c "$B" $'OPTION\tF1\tO1\ta\nOPTION\tF1\tO2\tb'
  J=$'OPTION\tF1\tO1\ta\nOPTJSON\tF1\tO1\t{"color":"GRAY","id":"O1","name":"a"}'
  c "$J" "$J"$'\nOPTION\tF1\tO3\tc'
  c "$J" $'OPTION\tF1\tO1\ta\nOPTJSON\tF1\tO1\t{"color":"BLUE","id":"O1","name":"a"}\nOPTION\tF1\tO3\tc'
)"
oc_want='0 NEW|1 LOST NEW|1 RENAMED RENAMEDTO NEW|1 NONEW|0 NEW|1 CHANGED NEW|'
if [[ "$oc_got" == "$oc_want" ]]; then
  pass "option check  a lost, renamed or recoloured option, or a missing new one, is reported"
else
  fail "option check  gh_tasks_option_check decided wrongly: got '$oc_got', want '$oc_want'"
fi

# Which new option is this run's: by name, exactly and then ignoring case, so an
# option someone else added while a failed request was re-read is not taken for
# it. Only GitHub's own answer, which holds just what was sent, is loose and
# falls back to its one new option. 1.10 is not 1.1.
oo_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  o() {
    local r
    r="$(gh_tasks_option_ours "$1" "$2" "${3:-}" | tr '\t' ':' | paste -sd'|' -)"
    printf '%s ' "${r:--}"
  }
  o $'NEW\tN9\tHotfix\nNEW\tN1\tv2' v2
  o $'NEW\tN1\tV2' v2
  o $'NEW\tN1\tv-2' v2 loose
  o $'NEW\tN1\tv-2' v2
  o $'NEW\tN1\t1.10' 1.1
  o NONEW v2 loose
)"
oo_want='OURS:v2|OTHER:Hotfix OURS:V2 OURS:v-2 OTHER:v-2 OTHER:1.10 - '
if [[ "$oo_got" == "$oo_want" ]]; then
  pass "option ours   the new option is matched by name; only GitHub's answer falls back to its one"
else
  fail "option ours   gh_tasks_option_ours picked wrongly: got '$oo_got', want '$oo_want'"
fi

# A value a single-select field does not have is refused with the command that
# adds it. Parsed as a shell would parse it, the command must give back the
# exact field and value -- a quote, $( ) or a backtick in either must neither
# break it nor run -- and must aim at the refused command's board: --repo
# always, --owner and --number only when that command named the board, since
# naming it skips the declared-visibility check discovery makes. An iteration
# takes no new values, a value matching two options is a tie rather than a
# missing value, and a value gh_tasks_field.sh refuses would only be refused
# again, as would a field or value shaped like one of its flags or --help, so
# none of those gets the command.
oh_v=$'it\'s "$(exit 7)" `false` \\ z'
oh_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  R=$'FIELD\tSINGLE_SELECT\tF1\tRelease\nOPTION\tF1\tO1\tAb\nOPTION\tF1\tO2\taB\nFIELD\tITERATION\tF2\tSprint\nOPTION\tF2\tI1\tOne'
  h() {
    local out
    out="$( ( gh_tasks_field_value "$R" "$@" ) 2>&1 >/dev/null )" || true
    case "$out" in
      (*"To add it as a new value: "*) printf '%s\n' "${out##*To add it as a new value: }" ;;
      (*) printf -- '-\n' ;;
    esac
  }
  h F1 SINGLE_SELECT "Rel'ease" "$oh_v" o/r acme 5 link
  h F1 SINGLE_SELECT Release "$oh_v" o/r acme 5 explicit
  h F2 ITERATION Sprint Nope o/r acme 5 link
  h F1 SINGLE_SELECT Release ab o/r acme 5 link
  h F1 SINGLE_SELECT Release ' x' o/r acme 5 link
  h F1 SINGLE_SELECT Release $'x\ty' o/r acme 5 link
  h F1 SINGLE_SELECT Release --help o/r acme 5 link
  h F1 SINGLE_SELECT --dry-run x o/r acme 5 link
)"
oh_got="$(printf '%s\n' "$oh_got" | OH_V="$oh_v" python3 -c '
import os, shlex, sys
v = os.environ["OH_V"]
base = ["gh_tasks_field.sh", "--field"]
want = [
    base + ["Rel" + chr(39) + "ease", "--add-option", v, "--repo", "o/r"],
    base + ["Release", "--add-option", v, "--repo", "o/r", "--owner", "acme", "--number", "5"],
    "-", "-", "-", "-", "-", "-",
]
got = [l if l == "-" else shlex.split(l) for l in sys.stdin.read().splitlines()]
print("ok" if got == want else "got %r" % got)
' 2>&1)"
if [[ "$oh_got" == "ok" ]]; then
  pass "option hint   a missing value gets the quoted command that adds it, on the same board"
else
  fail "option hint   the command naming gh_tasks_field.sh is wrong: $oh_got"
fi

# A name holding a line break would start a tagged line of its own, so every
# .name or .title put into a jq string must end in the line-break gsub or in
# tojson. The scan reads each \( ) interpolation to its matching paren, since
# one can nest a select( ), and flags a name joined on with + as well. It checks
# those two forms only, one line at a time. The canary is scanned in the same
# run: its first three lines must be flagged and its last two must not, and an
# awk that cannot read a file fails the check instead of finding nothing.
ln_scan() {
  awk '
    BEGIN { safe = "| gsub(\"[\\r\\n]\"; \"\\ufffd\")" }
    function unsafe(body,   t) {
      if (body !~ /\.(name|title)([^A-Za-z_]|$)/) return 0
      t = body; sub(/[ \t]+$/, "", t)
      if (t ~ /[|][ \t]*tojson$/) return 0
      if (length(t) >= length(safe) && substr(t, length(t) - length(safe) + 1) == safe) return 0
      return 1
    }
    {
      if ($0 ~ /\+[ \t]*(\$[A-Za-z_]+)?\.(name|title)([^A-Za-z_]|$)/) print FILENAME ":" FNR ": " $0
      rest = $0
      while ((i = index(rest, "\\(")) > 0) {
        rest = substr(rest, i + 2); depth = 1; body = ""
        for (j = 1; j <= length(rest) && depth > 0; j++) {
          c = substr(rest, j, 1)
          if (c == "(") depth++
          else if (c == ")") depth--
          if (depth > 0) body = body c
        }
        if (unsafe(body)) print FILENAME ":" FNR ": " body
      }
    }' "$@"
}
ln_tmp=$(mktemp -d "${TMPDIR:-/tmp}/validate-lines.XXXXXX") \
  || { echo "validate.sh: cannot create a temporary directory under ${TMPDIR:-/tmp}" >&2; exit 1; }
printf '%s\n' \
  '"LABEL\t\(.id)\t\(.name)"' \
  '"ITEM\t" + .title' \
  '"OPTION\t\(.name | gsub("a"; "b"))"' \
  '"OPTION\t\(.name | gsub("[\r\n]"; "\ufffd"))"' \
  '"TITLE\t\($p.title | tojson)"' > "$ln_tmp/canary.sh"
ln_rc=0
ln_out="$(ln_scan "$ln_tmp/canary.sh" plugin/bin/*.sh plugin/bin/lib/*.sh)" || ln_rc=$?
ln_canary="$(printf '%s\n' "$ln_out" | grep -F "$ln_tmp/canary.sh:" | cut -d: -f2 | paste -sd' ' -)"
ln_raw="$(printf '%s\n' "$ln_out" | grep -vF "$ln_tmp/canary.sh:")"
rm -rf "$ln_tmp"
if [[ "$ln_rc" -ne 0 ]]; then
  fail "line-safe    the scan could not read every file (awk exit $ln_rc), so it checked nothing"
elif [[ "$ln_canary" != "1 2 3" ]]; then
  fail "line-safe    the canary flagged lines '$ln_canary', want '1 2 3', so the scan is not live"
elif [[ -n "$ln_raw" ]]; then
  fail "line-safe    a name reaches a jq string with its line breaks intact: $ln_raw"
else
  pass "line-safe    every \\( ) or + of a .name or .title has its line breaks replaced"
fi

# What gh_tasks_field.sh refuses as an option name, and what the hint above
# stays silent for. A tab or \001 is a control character, which
# gh_tasks_json_string would drop or the name's matching would not see.
of_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  for v in '' '  ' 'a b' ' a' 'a ' $'a\nb' $'a\tb' $'v2\001' $'\177' 'café'; do
    f="$(gh_tasks_option_name_fault "$v")"
    printf '%s ' "${f:--}"
  done
)"
of_want='blank blank - edges edges lines control control control - '
if [[ "$of_got" == "$of_want" ]]; then
  pass "option names  blank, multi-line, control-character and edge-space names are refused"
else
  fail "option names  gh_tasks_option_name_fault judged wrongly: got '$of_got', want '$of_want'"
fi

# gh_tasks_field.sh refuses a bad --color, --add-option or --description before
# it calls gh at all. A stub gh records every call; the last case is valid, and
# reaching the stub is what proves the stub would have seen an early call.
fr_tmp=$(mktemp -d "${TMPDIR:-/tmp}/validate-field.XXXXXX") \
  || { echo "validate.sh: cannot create a temporary directory under ${TMPDIR:-/tmp}" >&2; exit 1; }
printf '#!/bin/sh\necho called >> "%s/calls"\nexit 1\n' "$fr_tmp" > "$fr_tmp/gh"
chmod +x "$fr_tmp/gh"
fr() {
  rm -f "$fr_tmp/calls"
  PATH="$fr_tmp:$PATH" HOME="$fr_tmp" plugin/bin/gh_tasks_field.sh --field F \
    --repo o/r --owner acme --number 5 "$@" >/dev/null 2>&1
  printf '%s%s ' "$?" "$([[ -e "$fr_tmp/calls" ]] && echo gh)"
}
fr_got="$(
  fr --add-option x --color 'yellow orange'
  fr --add-option $'v2\001'
  fr --add-option x --description $'a\001b'
  fr --add-option ' x'
  fr --add-option $'a\nb'
  fr --add-option x --color blue --description $'two\nlines\tand a tab'
)"
rm -rf "$fr_tmp"
fr_want='1 1 1 1 1 1gh '
if [[ "$fr_got" == "$fr_want" ]]; then
  pass "field input  a bad colour, option name or description refuses before gh is called"
else
  fail "field input  gh_tasks_field.sh judged its input wrongly: got '$fr_got', want '$fr_want'"
fi

# gh_tasks_field.sh after the send, against a stub gh that answers each call
# from a fixture through the script's own --jq, so the tagged lines are the real
# ones and a drift in their columns breaks a case. Each case gives the exit code
# and what must be printed. A failed or unreadable request is followed by a
# fresh read; an option someone else added must not pass for this run's; a name
# holding a tab is named whole; a signal names the step it stopped. The clean
# case also checks the request carried every option as read, ids included.
if ! command -v jq >/dev/null 2>&1; then
  warn "field send   skipped: jq is not installed, and the stub gh needs it to apply the script's --jq"
else
  fs_tmp=$(mktemp -d "${TMPDIR:-/tmp}/validate-send.XXXXXX") \
    || { echo "validate.sh: cannot create a temporary directory under ${TMPDIR:-/tmp}" >&2; exit 1; }
  cat > "$fs_tmp/send.py" <<'SEND_PY'
import json, os, subprocess, sys

tmp = sys.argv[1]
stub = os.path.join(tmp, "bin")
os.mkdir(stub)
GH = r"""#!/usr/bin/env bash
# A resolve, a node read or a send, counted per kind and answered from that
# turn of the case: .kill signals the script, .fail refuses, .json answers.
d="$FS_CASE"
expr=""
input=0
query=""
while [ $# -gt 0 ]; do
  case "$1" in
    (--jq) expr="$2"; shift 2 ;;
    (--input) input=1; shift 2 ;;
    (-f|-F) case "$2" in (query=*) query="${2#query=}" ;; esac; shift 2 ;;
    (*) shift ;;
  esac
done
if [ "$input" = 1 ]; then
  kind=send
  cat > "$d/sent.json"
else
  case "$query" in (*"node(id:"*) kind=node ;; (*) kind=resolve ;; esac
fi
n=$(( $(cat "$d/$kind.count" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$d/$kind.count"
f="$d/$kind.$n"
if [ -e "$f.kill" ]; then
  i=0
  while [ ! -s "$d/pid" ] && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
  kill -TERM "$(cat "$d/pid")"
fi
if [ -e "$f.fail" ]; then echo "gh: HTTP 502 (stub)" >&2; exit 1; fi
if [ -e "$f.json" ]; then exec jq -r "$expr" "$f.json"; fi
exit 0
"""
with open(os.path.join(stub, "gh"), "w") as fh:
    fh.write(GH)
os.chmod(os.path.join(stub, "gh"), 0o755)

def opt(i, n, c="GRAY", d=""):
    return {"id": i, "name": n, "color": c, "description": d}

A, B, Q = opt("O1", "a"), opt("O2", "b", "BLUE", "kept"), opt("O3", "Q3\tshipped", "GREEN")
BEFORE = [A, B, Q]
OURS, HOT = opt("N1", "v2"), opt("N9", "Hotfix", "RED")

def field(o):
    return {"id": "F1", "options": o}

def node(o):
    return {"data": {"node": field(o)}}

def sent(o):
    return {"data": {"updateProjectV2Field": {"projectV2Field": field(o)}}}

RESOLVE = {"data": {
    "repositoryOwner": {"projectV2": {
        "id": "P1", "number": 5, "title": "Board", "url": "https://example.invalid/board",
        "public": False, "fields": {"totalCount": 1, "nodes": [{
            "id": "F1", "name": "Release", "dataType": "SINGLE_SELECT",
            "options": [{"id": o["id"], "name": o["name"]} for o in BEFORE]}]}}},
    "repository": {"id": "R1", "nameWithOwner": "o/r", "visibility": "PRIVATE",
                   "hasIssuesEnabled": True, "labels": {"totalCount": 0, "nodes": []}}}}

LATER = "GitHub may still apply the request after this"
CASES = [
    ("clean", {"send.1.json": sent(BEFORE + [OURS])}, 0, ['"option": "v2"', '"warnings": []']),
    ("refused", {"send.1.fail": "", "node.2.json": node(BEFORE)}, 1,
     ["v2' was not added and nothing else changed", LATER]),
    ("landed", {"send.1.fail": "", "node.2.json": node(BEFORE + [OURS])}, 0,
     ["the update failed, but a fresh read", '"option": "v2"']),
    ("unreadable", {"node.2.json": node(BEFORE + [OURS])}, 0, ["could not be read, but a fresh read"]),
    ("unknown", {"send.1.fail": "", "node.2.fail": ""}, 1, ["could not be read afterwards"]),
    ("lost", {"send.1.json": sent([A, B, OURS])}, 1, ["Q3\tshipped' is gone"]),
    ("renamed", {"send.1.json": sent([A, B, opt("O3", "Q3\tdone", "GREEN"), OURS])}, 1,
     ["Q3\tshipped' now reads 'Q3\tdone"]),
    ("changed", {"send.1.json": sent([A, opt("O2", "b", "RED", "kept"), Q, OURS])}, 1,
     ["b' kept its name, but its colour"]),
    ("foreign", {"send.1.fail": "", "node.2.json": node(BEFORE + [HOT])}, 1,
     ["v2' is not among them", "Hotfix' appeared, which this run did not add", LATER]),
    ("both", {"send.1.fail": "", "node.2.json": node(BEFORE + [HOT, OURS])}, 0,
     ['"option": "v2"', "Hotfix' also appeared"]),
    ("respelt", {"send.1.json": sent(BEFORE + [opt("N1", "v-2")])}, 0,
     ["GitHub stored the option as 'v-2"]),
    ("stop-send", {"send.1.kill": ""}, 143, ["Stopped while the update was being sent"]),
    ("stop-reread", {"send.1.fail": "", "node.2.kill": "", "node.2.json": node(BEFORE)}, 143,
     ["Stopped while reading the field again after the update failed"]),
]

bad = []
for name, files, want_rc, says in CASES:
    d = os.path.join(tmp, name)
    os.mkdir(d)
    files = dict(files, **{"resolve.1.json": RESOLVE, "node.1.json": node(BEFORE)})
    for fn, body in files.items():
        with open(os.path.join(d, fn), "w") as fh:
            fh.write(body if isinstance(body, str) else json.dumps(body))
    env = dict(os.environ, PATH=stub + os.pathsep + os.environ["PATH"], HOME=d, FS_CASE=d)
    p = subprocess.Popen(
        ["plugin/bin/gh_tasks_field.sh", "--field", "Release", "--add-option", "v2",
         "--repo", "o/r", "--owner", "acme", "--number", "5"],
        env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
    with open(os.path.join(d, "pid"), "w") as fh:
        fh.write(str(p.pid))
    out, err = p.communicate()
    if p.returncode != want_rc:
        bad.append("%s: exit %s, want %s: %s" % (name, p.returncode, want_rc, err.strip()))
    for say in says:
        if say not in out + err:
            bad.append("%s: never says %r" % (name, say))
    if name == "clean":
        b = json.load(open(os.path.join(d, "sent.json")))["variables"]
        want = BEFORE + [{"name": "v2", "color": "GRAY", "description": ""}]
        if b.get("f") != "F1" or b.get("o") != want:
            bad.append("clean: the request carried %r" % b)
print("; ".join(bad) or "ok")
SEND_PY
  fs_got="$(python3 "$fs_tmp/send.py" "$fs_tmp" 2>&1)"
  rm -rf "$fs_tmp"
  if [[ "$fs_got" == ok ]]; then
    pass "field send   a failed, unreadable, partial or interrupted update is reported as what it was"
  else
    fail "field send   gh_tasks_field.sh misreported an update: $fs_got"
  fi
fi

# gh_tasks_board.sh and gh_tasks_show.sh read the issue's own status, and
# gh_tasks_show.sh its milestone, against a stub gh that answers each call from a
# fixture through the script's own --jq and keeps each query it was sent.
# The stub drops every status key from its answer when the query does not ask
# for one, and in a case marked "refuse" it fails any query that does, the way
# GitHub fails a field its schema lacks. `asked` records, per call, whether the
# status was requested (S) or not (-), so a retry that should not happen, or a
# second one, shows up even when the exit code would not.
if ! command -v jq >/dev/null 2>&1; then
  warn "issue status skipped: jq is not installed, and the stub gh needs it to apply the script's --jq"
else
  is_tmp=$(mktemp -d "${TMPDIR:-/tmp}/validate-status.XXXXXX") \
    || { echo "validate.sh: cannot create a temporary directory under ${TMPDIR:-/tmp}" >&2; exit 1; }
  cat > "$is_tmp/status.py" <<'STATUS_PY'
import json, os, subprocess, sys

tmp = sys.argv[1]
stub = os.path.join(tmp, "bin")
os.mkdir(stub)
GH = r"""#!/usr/bin/env bash
d="$IS_CASE"
expr=""
query=""
while [ $# -gt 0 ]; do
  case "$1" in
    (--jq) expr="$2"; shift 2 ;;
    (-f|-F) case "$2" in (query=*) query="${2#query=}" ;; esac; shift 2 ;;
    (*) shift ;;
  esac
done
n=$(( $(cat "$d/count" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$d/count"
printf '%s' "$query" > "$d/query.$n"
case "$query" in
  (*"status {"*) printf '%s' S >> "$d/asked"; asked=1 ;;
  (*) printf '%s' - >> "$d/asked"; asked=0 ;;
esac
f="$d/call.$n"
if [ -e "$f.scope" ]; then
  echo "gh: your token is missing required scopes [read:project]" >&2; exit 1
fi
if [ -e "$f.missing" ]; then
  echo "gh: Could not resolve to a Repository with the name 'o/r'." >&2; exit 1
fi
if [ "$asked" = 1 ] && [ -e "$d/refuse" ]; then
  echo "gh: Field 'status' doesn't exist on type 'Issue'" >&2; exit 1
fi
if [ -e "$f.fail" ]; then echo "gh: HTTP 502 (stub)" >&2; exit 1; fi
if [ "$asked" = 1 ]; then exec jq -r "$expr" "$f.json"; fi
jq 'walk(if type == "object" then del(.status) else . end)' "$f.json" | jq -r "$expr"
"""
with open(os.path.join(stub, "gh"), "w") as fh:
    fh.write(GH)
os.chmod(os.path.join(stub, "gh"), 0o755)

STARTED = {"name": "In progress", "category": {"key": "started"}}
WANT = {"name": "In progress", "category": "started"}

def issue(n, status, milestone=None):
    return {"number": n, "title": "t%d" % n, "state": "OPEN", "url": "u", "closedAt": None,
            "updatedAt": "2026-01-01T00:00:00Z", "body": "b", "createdAt": "2026-01-01T00:00:00Z",
            "author": {"login": "a"}, "repository": {"nameWithOwner": "o/r", "visibility": "PRIVATE"},
            "labels": {"totalCount": 0, "nodes": []}, "assignees": {"totalCount": 0, "nodes": []},
            "milestone": milestone, "parent": None, "subIssues": {"totalCount": 0, "nodes": []},
            "comments": {"totalCount": 0, "nodes": []}, "projectItems": {"totalCount": 0, "nodes": []},
            "status": status}

def page(nums, more=False):
    items = [{"fieldValues": {"totalCount": 0, "nodes": []}, "content": issue(n, STARTED if n == 1 else None)}
             for n in nums]
    return {"data": {"repositoryOwner": {"projectV2": {
        "number": 5, "title": "Board", "url": "u",
        "fields": {"totalCount": 0, "nodes": []},
        "items": {"totalCount": 3, "pageInfo": {"hasNextPage": more, "endCursor": "C1" if more else None},
                  "nodes": items}}}}}

def one(status, milestone=None):
    return {"data": {"repository": {"issue": issue(7, status, milestone)}}}

V1 = {"title": "v1"}

BOARD = ["plugin/bin/gh_tasks_board.sh", "--owner", "acme", "--number", "5"]
SHOW = ["plugin/bin/gh_tasks_show.sh", "7", "--repo", "o/r"]
P = page([1, 2])
NOTE = "failed when it asked for"
# (name, command, files, exit, asked, the issueStatus values, whether the note is given)
CASES = [
    ("board", BOARD, {"call.1.json": P}, 0, "S", [WANT, None], False),
    ("board-refused", BOARD, {"refuse": "", "call.1.json": P, "call.2.json": P}, 0, "S-", [None, None], True),
    ("board-refused-twice", BOARD, {"refuse": "", "call.2.fail": ""}, 1, "S-", None, False),
    ("board-scope", BOARD, {"call.1.scope": ""}, 77, "S", None, False),
    ("board-missing", BOARD, {"call.1.missing": ""}, 44, "S", None, False),
    ("board-later-page", BOARD + ["--all"], {"call.1.json": page([1, 2], True), "call.2.fail": ""}, 1, "SS", None, False),
    ("show", SHOW, {"call.1.json": one(STARTED, V1)}, 0, "S", [WANT], False),
    ("show-none", SHOW, {"call.1.json": one(None)}, 0, "S", [None], False),
    ("show-refused", SHOW, {"refuse": "", "call.2.json": one(STARTED, V1)}, 0, "S-", [None], True),
    ("show-scope", SHOW, {"call.1.scope": ""}, 77, "S", None, False),
    ("show-missing", SHOW, {"call.1.missing": ""}, 1, "S", None, False),
]
# The milestone gh_tasks_show.sh reports, for the cases whose output is checked.
MILESTONE = {"show": "v1", "show-none": None, "show-refused": "v1"}

bad = []
for name, cmd, files, want_rc, want_asked, want_status, want_note in CASES:
    d = os.path.join(tmp, name)
    os.mkdir(d)
    for fn, body in files.items():
        with open(os.path.join(d, fn), "w") as fh:
            fh.write(body if isinstance(body, str) else json.dumps(body))
    env = dict(os.environ, PATH=stub + os.pathsep + os.environ["PATH"], HOME=d, IS_CASE=d,
               GH_TASKS_CONFIG=os.path.join(d, "none.conf"))
    try:
        p = subprocess.run(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           universal_newlines=True, timeout=30)
    except subprocess.TimeoutExpired:
        bad.append("%s: still running after 30s" % name)
        continue
    asked = open(os.path.join(d, "asked")).read() if os.path.exists(os.path.join(d, "asked")) else ""
    if p.returncode != want_rc:
        bad.append("%s: exit %s, want %s: %s" % (name, p.returncode, want_rc, p.stderr.strip()))
    if asked != want_asked:
        bad.append("%s: asked %r, want %r" % (name, asked, want_asked))
    if want_status is None:
        continue
    try:
        out = json.loads(p.stdout)
    except ValueError:
        bad.append("%s: output is not JSON: %r" % (name, p.stdout[:200]))
        continue
    got = [i.get("issueStatus", "absent") for i in out["items"]] if "items" in out else [out.get("issueStatus", "absent")]
    if got != want_status:
        bad.append("%s: issueStatus %r, want %r" % (name, got, want_status))
    noted = any(NOTE in w for w in out.get("warnings", []))
    if noted != want_note:
        bad.append("%s: the note that statuses went unread is %s" % (name, "given" if noted else "missing"))
    if name not in MILESTONE:
        continue
    if out.get("milestone", "absent") != MILESTONE[name]:
        bad.append("%s: milestone %r, want %r" % (name, out.get("milestone", "absent"), MILESTONE[name]))
    # The stub answers from its fixture whatever the query asks, so only the query
    # shows the issue's milestone was requested. The board-field fragment names
    # milestone { title } as well, so its lines are set aside: without that, a
    # query that drops the issue's milestone still passes.
    for q in sorted(f for f in os.listdir(d) if f.startswith("query.")):
        lines = open(os.path.join(d, q)).read().splitlines()
        if not any("milestone { title }" in l and "ProjectV2ItemField" not in l for l in lines):
            bad.append("%s: %s does not ask for the issue's milestone" % (name, q))
print("; ".join(bad) or "ok")
STATUS_PY
  is_got="$(python3 "$is_tmp/status.py" "$is_tmp" 2>&1)"
  rm -rf "$is_tmp"
  if [[ "$is_got" == ok ]]; then
    pass "issue status a task's own status and milestone are read, and a read refused over the status is made once more without it"
  else
    fail "issue status gh_tasks_board.sh or gh_tasks_show.sh misread the issue status or milestone: $is_got"
  fi
fi

# gh_tasks_status_pick decides which issue status a name means, on fixed lines.
# A tie or an unread list refuses rather than choosing, and the closing state
# and reason come back with the pick so the caller can refuse it and name the
# close that would set it.
sp_got="$(
  # shellcheck source=../plugin/bin/lib/gh_tasks_lib.sh
  . plugin/bin/lib/gh_tasks_lib.sh
  pick() {
    local r rc=0
    r="$(gh_tasks_status_pick "$1" "$2" o/r 2>/dev/null)" || rc=$?
    printf '%s %s\n' "$rc" "$(printf '%s' "$r" | tr '\t' '|')"
  }
  L=$'STATUSESTOTAL\t3\nSTATUS\tS1\tOPEN\t-\tIn progress\nSTATUS\tS2\tOPEN\t-\tin progress\nSTATUS\tS3\tCLOSED\tCOMPLETED\tDone'
  pick "$L" "In progress"; pick "$L" "IN PROGRESS"; pick "$L" "done"; pick "$L" "Nope"
  L=$'STATUSESTOTAL\t150\nSTATUS\tS9\tOPEN\t-\tTodo'
  pick "$L" "todo"; pick "$L" "Todo"
  pick $'STATUSESTOTAL\t0' "Todo"
)"
sp_want=$'0 S1|OPEN|-|In progress\n1 \n0 S3|CLOSED|COMPLETED|Done\n1 \n1 \n0 S9|OPEN|-|Todo\n1 '
if [[ "$sp_got" == "$sp_want" ]]; then
  pass "status pick  exact before case-folded; a tie, an unread list and no match refuse"
else
  fail "status pick  gh_tasks_status_pick chose wrongly (rc id|state|reason|name, one per case):"
  diff <(printf '%s\n' "$sp_want") <(printf '%s\n' "$sp_got") | sed 's/^/        /'
fi

# gh_tasks_update.sh --status, against a stub gh that answers each call from a
# fixture through the script's own --jq. `calls` records each call as Q for a
# query, S for the status, F for a board field, N for a note and M for any other
# mutation, so a refusal that still wrote, or a write out of order, shows up even
# when the exit code would not. `sent` records the status ID the mutation
# carried. The refusals pass --title too: a refusal moved after the first write
# sends it.
if ! command -v jq >/dev/null 2>&1; then
  warn "status set   skipped: jq is not installed, and the stub gh needs it to apply the script's --jq"
else
  ss_tmp=$(mktemp -d "${TMPDIR:-/tmp}/validate-setstatus.XXXXXX") \
    || { echo "validate.sh: cannot create a temporary directory under ${TMPDIR:-/tmp}" >&2; exit 1; }
  cat > "$ss_tmp/setstatus.py" <<'SETSTATUS_PY'
import json, os, signal, subprocess, sys, time

tmp = sys.argv[1]
stub = os.path.join(tmp, "bin")
os.mkdir(stub)
GH = r"""#!/usr/bin/env bash
d="$SS_CASE"
expr=""
query=""
sid=""
while [ $# -gt 0 ]; do
  case "$1" in
    (--jq) expr="$2"; shift 2 ;;
    (-f|-F)
      case "$2" in
        (query=*) query="${2#query=}" ;;
        (s=*) sid="${2#s=}" ;;
      esac
      shift 2 ;;
    (*) shift ;;
  esac
done
n=$(( $(cat "$d/count" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$d/count"
case "$query" in
  (mutation*setIssueStatus*) printf '%s' S >> "$d/calls" ;;
  (mutation*updateProjectV2ItemFieldValue*) printf '%s' F >> "$d/calls" ;;
  (mutation*addComment*) printf '%s' N >> "$d/calls" ;;
  (mutation*) printf '%s' M >> "$d/calls" ;;
  (*) printf '%s' Q >> "$d/calls" ;;
esac
if [ -n "$sid" ]; then printf '%s' "$sid" >> "$d/sent"; fi
f="$d/call.$n"
if [ -e "$f.scope" ]; then
  echo "gh: your token is missing required scopes [read:project]" >&2; exit 1
fi
if [ -e "$f.fail" ]; then echo "gh: HTTP 502 (stub)" >&2; exit 1; fi
if [ -e "$f.sleep" ]; then sleep "$(cat "$f.sleep")"; fi
exec jq -r "$expr" "$f.json"
"""
with open(os.path.join(stub, "gh"), "w") as fh:
    fh.write(GH)
os.chmod(os.path.join(stub, "gh"), 0o755)

# others lists the issue's items on other boards as (id, number, public,
# owner); total, when given, is a count past the items listed.
def resolve(state="OPEN", vis="PRIVATE", public=False, on_board=True, others=(), total=None):
    def item(pid, num, pub, owner):
        return {"id": "IT-" + pid, "project": {"id": pid, "number": num, "public": pub, "owner": {"login": owner}}}
    items = ([dict(item("P1", 5, public, "acme"), id="IT1")] if on_board else []) + [item(*o) for o in others]
    return {"data": {
        "repositoryOwner": {"projectV2": {"id": "P1", "number": 5, "title": "Board", "url": "u",
                                          "public": public,
                                          "fields": {"totalCount": 2, "nodes": [
                                              {"id": "F1", "name": "Status", "dataType": "SINGLE_SELECT",
                                               "options": [{"id": "O1", "name": "Todo"},
                                                           {"id": "O2", "name": "Done"}]},
                                              {"id": "F2", "name": "Area", "dataType": "TEXT"}]}}},
        "repository": {"id": "R1", "nameWithOwner": "o/r", "visibility": vis, "hasIssuesEnabled": True,
                       "labels": {"totalCount": 0, "nodes": []},
                       "issue": {"id": "I1", "number": 7, "title": "t", "state": state, "url": "u",
                                 "parent": None,
                                 "projectItems": {"totalCount": total or len(items), "nodes": items}}}}}

def statuses(current="S2", canset=True, state="OPEN", listed=True):
    nodes = [("S1", "Todo", "OPEN", None), ("S2", "Backlog", "OPEN", None), ("S4", "In progress", "OPEN", None),
             ("S5", "Done", "CLOSED", "COMPLETED"), ("S7", "Not planned", "CLOSED", "NOT_PLANNED"),
             ("S8", "Duplicate", "CLOSED", "DUPLICATE"), ("S9", "Shut", "CLOSED", None), ("S6", "Odd", None, None)]
    cur = next(({"id": i, "name": n} for i, n, _, _ in nodes if i == current), None)
    return {"data": {"repository": {
        "planningStatuses": {"totalCount": len(nodes),
                             "nodes": [{"id": i, "name": n, "category": s and {"state": s, "stateReason": r}}
                                       for i, n, s, r in nodes]} if listed else None,
        "issue": {"state": state, "status": cur, "viewerCanSetStatus": canset}}}}

def stored(sid, name):
    return {"data": {"setIssueStatus": {"issue": {"status": sid and {"id": sid, "name": name}}}}}

def state(value):
    return {"data": {"repository": {"issue": {"state": value}}}}

AUTOCLOSE = {"data": {"repositoryOwner": {"projectV2": {"workflows": {"nodes": [
    {"name": "Auto-close issue", "enabled": True}]}}}}}
FIELD = {"data": {"updateProjectV2ItemFieldValue": {"projectV2Item": {"id": "IT1"}}}}
COMMENT = {"data": {"addComment": {"commentEdge": {"node": {"url": "https://c"}}}}}
RUN = ["plugin/bin/gh_tasks_update.sh", "7", "--repo", "o/r", "--owner", "acme", "--number", "5"]
SET = RUN + ["--status", "in progress"]
ALSO = ["--title", "New"]
OK = {"call.1.json": resolve(), "call.2.json": statuses(), "call.3.json": stored("S4", "In progress")}
# The same run with a board Status that makes the board close the issue.
BOARD = ["--field", "Status=Done"]
SHUT = {"call.1.json": resolve(), "call.2.json": AUTOCLOSE, "call.3.json": statuses(),
        "call.4.json": stored("S4", "In progress"), "call.5.json": FIELD, "call.6.json": state("CLOSED")}
MOVED = [{"issueStatus": {"from": "Backlog", "to": "In progress"}}]
CLOSE = ["plugin/bin/gh_tasks_close.sh", "7", "--repo", "o/r", "--owner", "acme", "--number", "5"]
def closed(reason):
    return {"data": {"closeIssue": {"issue": {"state": "CLOSED", "stateReason": reason}}}}
def named(name):
    return {"data": {"repository": {"issue": {"status": name and {"name": name}}}}}
SHUT_NP = {"call.1.json": resolve(), "call.2.json": named("Backlog"), "call.3.json": COMMENT,
           "call.4.json": closed("NOT_PLANNED"), "call.5.json": named("Not planned")}
CLOSED_NP = [{"comment": "https://c"}, {"closed": "NOT_PLANNED"}]
BOARDED = [{"field": "Status", "value": "Done"}]

# gh_tasks_add.sh and gh_tasks_close.sh judge board fields by the board. An add
# writes a field with --field or through the board's Item added to project
# workflow, and a close sets Status through the Item closed workflow of every
# board holding the issue, so a public board needs --public-ok for either.
def workflows(autoclose=True, itemclosed=True, itemadded=False):
    return {"data": {"repositoryOwner": {"projectV2": {"workflows": {"nodes": [
        {"name": "Auto-close issue", "enabled": autoclose}, {"name": "Item closed", "enabled": itemclosed},
        {"name": "Item added to project", "enabled": itemadded}]}}}}}
ADD = ["plugin/bin/gh_tasks_add.sh", "--title", "New", "--repo", "o/r", "--owner", "acme", "--number", "5"]
CREATED = {"data": {"createIssue": {"issue": {"id": "I9", "number": 9, "url": "https://i/9"}}}}
ADDED = {"data": {"addProjectV2ItemById": {"item": {"id": "IT9"}}}}
AREA = ["--field", "Area=x"]
AREA_SET = [{"field": "Area", "value": "x"}]
def made(fields, state="OPEN"):
    return {"fields": fields, "state": state}
PUB = resolve(public=True)
CLOSING = {"call.3.json": named("Backlog"), "call.4.json": closed("COMPLETED"), "call.5.json": named("Done")}
CLOSED_DONE = [{"closed": "COMPLETED"}, {"issueStatus": {"from": "Backlog", "to": "Done"}}]
CLOSING_NOW = {"call.2.json": named("Backlog"), "call.3.json": closed("COMPLETED"), "call.4.json": named("Done")}
ON_9 = [("P9", 9, True, "acme")]
# A full page of other private boards, so the list reads as cut short.
PAGE = [("P%d" % n, n, False, "acme") for n in range(10, 30)]

# (name, args, files, exit, calls, sent, applied or planned, a warning, a line of stderr)
CASES = [
    ("set", SET, OK, 0, "QQS", "S4", MOVED, None, None),
    ("exact", RUN + ["--status", "In progress"], OK, 0, "QQS", "S4", MOVED, None, None),
    ("stored-name", SET, dict(OK, **{"call.3.json": stored("S4", "In Progress")}), 0, "QQS", "S4",
     [{"issueStatus": {"from": "Backlog", "to": "In Progress"}}], None, None),
    ("other-stored", SET + ["--note", "why"], dict(OK, **{"call.3.json": stored("S2", "Backlog")}), 1, "QQS",
     "S4", None, None, "answered that #7 has 'Backlog'"),
    ("from-none", SET, dict(OK, **{"call.2.json": statuses(current=None)}), 0, "QQS", "S4",
     [{"issueStatus": {"from": None, "to": "In progress"}}], None, None),
    ("dry-run", SET + ["--dry-run"], OK, 0, "QQ", "", MOVED, None, None),
    ("same", RUN + ["--status", "backlog"], OK, 0, "QQ", "", [], "already has the status", None),
    ("same-public", RUN + ["--status", "backlog"], dict(OK, **{"call.1.json": resolve(vis="PUBLIC")}), 0, "QQ",
     "", [], "already has the status", None),
    ("with-note", SET + ["--note", "why"], dict(OK, **{"call.4.json": COMMENT}), 0, "QQSN", "S4",
     MOVED + [{"comment": "https://c"}], None, None),
    ("no-status", RUN + ["--note", "why"], {"call.1.json": resolve(), "call.2.json": COMMENT}, 0, "QN", "",
     [{"comment": "https://c"}], None, None),
    ("board-closes", SET + BOARD, SHUT, 0, "QQQSFQ", "S4", MOVED + BOARDED, "closing may have replaced it", None),
    # Waits the full five seconds; state is null rather than the OPEN it began as.
    ("state-unread", SET + BOARD, dict({k: v for k, v in SHUT.items() if k != "call.6.json"},
     **{"call.%d.fail" % n: "" for n in range(6, 11)}), 0, "QQQSFQQQQQ", "S4",
     {"applied": MOVED + BOARDED, "state": None}, "could not read #7's state", None),
    ("same-board-closes", RUN + ["--status", "backlog"] + BOARD,
     dict(SHUT, **{"call.4.json": FIELD, "call.5.json": state("CLOSED")}), 0, "QQQFQ", "", BOARDED,
     "closing may have replaced it", None),
    ("field-fails", SET + BOARD, dict(SHUT, **{"call.5.fail": ""}), 1, "QQQSF", "S4", None, None,
     "The board's Status field may have been set"),
    ("note-fails", SET + BOARD + ["--note", "why"], dict(SHUT, **{"call.6.fail": ""}), 1, "QQQSFN", "S4", None,
     None, "The board's Status field was set"),
    ("closing", RUN + ALSO + ["--status", "done"], OK, 1, "QQ", "", None, None, "--reason completed"),
    ("closing-not-planned", RUN + ["--status", "not planned"], OK, 1, "QQ", "", None, None,
     "--reason not-planned"),
    ("closing-duplicate", RUN + ["--status", "duplicate"], OK, 1, "QQ", "", None, None, "--duplicate-of N"),
    ("closing-no-reason", RUN + ["--status", "shut"], OK, 1, "QQ", "", None, None, "the --reason that fits"),
    # gh_tasks_close.sh reads the issue's status around the close, before the note
    # so "from" is the status the task had, and a failed read never fails a close.
    ("close-status", CLOSE + ["--reason", "not-planned", "--note", "why"], SHUT_NP, 0, "QQNMQ", "",
     CLOSED_NP + [{"issueStatus": {"from": "Backlog", "to": "Not planned"}}], None, None),
    ("close-after-fails", CLOSE + ["--reason", "not-planned", "--note", "why"],
     dict(SHUT_NP, **{"call.5.fail": ""}), 0, "QQNMQ", "", CLOSED_NP, "after the close", None),
    ("close-before-fails", CLOSE + ["--reason", "not-planned", "--note", "why"],
     dict(SHUT_NP, **{"call.2.fail": ""}), 0, "QQNMQ", "",
     CLOSED_NP + [{"issueStatus": {"from": None, "to": "Not planned"}}], "before the close", None),
    ("close-no-status", CLOSE, dict(SHUT_NP, **{"call.2.json": named(None), "call.3.json": closed("COMPLETED"),
     "call.4.json": named(None)}), 0, "QQMQ", "",
     [{"closed": "COMPLETED"}, {"issueStatus": {"from": None, "to": None}}], None, None),
    # An empty answer to a status read reads as null; without that the output is
    # not JSON.
    ("close-empty-answer", CLOSE + ["--reason", "not-planned", "--note", "why"],
     dict(SHUT_NP, **{"call.2.json": "", "call.5.json": ""}), 0, "QQNMQ", "",
     CLOSED_NP + [{"issueStatus": {"from": None, "to": None}}], None, None),
    ("close-dry-run", CLOSE + ["--dry-run"], {"call.1.json": resolve()}, 0, "Q", "", [{"closed": "COMPLETED"}],
     None, None),
    ("no-category", RUN + ALSO + ["--status", "odd"], OK, 1, "QQ", "", None, None, "did not say whether"),
    ("closed-issue", SET + ALSO, {"call.1.json": resolve(state="CLOSED")}, 1, "Q", "", None, None, "is closed"),
    ("closed-since", SET + ALSO, dict(OK, **{"call.2.json": statuses(state="CLOSED")}), 1, "QQ", "", None, None,
     "is closed"),
    ("cannot-set", SET + ALSO, dict(OK, **{"call.2.json": statuses(canset=False)}), 1, "QQ", "", None, None,
     "cannot set"),
    # Fails if viewerCanSetStatus is checked ahead of the already-set skip.
    ("cannot-set-same", RUN + ["--status", "backlog", "--note", "why"],
     {"call.1.json": resolve(), "call.2.json": statuses(canset=False), "call.3.json": COMMENT}, 0, "QQN", "",
     [{"comment": "https://c"}], "already has the status", None),
    ("no-match", RUN + ALSO + ["--status", "Nope"], OK, 1, "QQ", "", None, None, "Done (closes the issue)"),
    ("none-listed", SET + ALSO, dict(OK, **{"call.2.json": statuses(listed=False)}), 1, "QQ", "", None, None,
     "returned no issue statuses"),
    ("empty-name", RUN + ["--status", " "], OK, 1, "", "", None, None, "needs a name"),
    ("public", SET, dict(OK, **{"call.1.json": resolve(vis="PUBLIC")}), 78, "QQ", "", None, None,
     "--public-ok"),
    ("public-ok", SET + ["--public-ok"], dict(OK, **{"call.1.json": resolve(vis="PUBLIC")}), 0, "QQS", "S4",
     MOVED, None, None),
    ("lookup-fails", SET, {"call.1.json": resolve(), "call.2.fail": ""}, 1, "QQ", "", None, None,
     "A retry may work"),
    ("lookup-scope", SET, {"call.1.json": resolve(), "call.2.scope": ""}, 77, "QQ", "", None, None, None),
    ("send-fails", SET, dict(OK, **{"call.3.fail": ""}), 1, "QQS", "S4", None, None,
     "may or may not have landed"),
    ("empty-answer", SET, dict(OK, **{"call.3.json": stored(None, None)}), 1, "QQS", "S4", None, None,
     "returned none"),
]

# A dict in the seventh place names output keys to compare; a warning starting
# with "!" must be absent.
GUARD_CASES = [
    ("add-public-board", ADD + AREA, {"call.1.json": PUB}, 78, "Q", "", None, None, "board 5 under acme is PUBLIC"),
    ("add-public-board-ok", ADD + AREA + ["--public-ok"],
     {"call.1.json": PUB, "call.2.json": CREATED, "call.3.json": ADDED, "call.4.json": FIELD}, 0, "QMMF", "",
     made(AREA_SET), None, None),
    # With no --field, only the Item added to project workflow writes a field.
    ("add-public-board-bare", ADD, {"call.1.json": PUB, "call.2.json": workflows(), "call.3.json": CREATED,
     "call.4.json": ADDED}, 0, "QQMM", "", made([]), None, None),
    ("add-item-added", ADD, {"call.1.json": PUB, "call.2.json": workflows(itemadded=True)}, 78, "QQ", "", None,
     None, "Item added to project workflow is on"),
    ("add-item-added-unread", ADD + ["--dry-run"], {"call.1.json": PUB, "call.2.fail": ""}, 78, "QQ", "", None,
     None, "could not be read"),
    ("add-item-added-ok", ADD + ["--public-ok"], {"call.1.json": PUB, "call.2.json": workflows(itemadded=True),
     "call.3.json": CREATED, "call.4.json": ADDED}, 0, "QQMM", "", made([]), "Item added to project workflow is on",
     None),
    ("add-public-repo", ADD + AREA, {"call.1.json": resolve(vis="PUBLIC")}, 78, "Q", "", None, None,
     "o/r is PUBLIC"),
    # No Status field, so no workflow lookup and no wait.
    ("add-no-status", ADD + AREA, {"call.1.json": resolve(), "call.2.json": CREATED, "call.3.json": ADDED,
     "call.4.json": FIELD}, 0, "QMMF", "", made(AREA_SET), None, None),
    ("add-status-dry", ADD + ["--field", "Status=Todo", "--dry-run"],
     {"call.1.json": resolve(), "call.2.json": workflows()}, 0, "QQ", "",
     made([{"field": "Status", "value": "Todo"}], None), "can close the new task", None),
    # The only case that waits the full five seconds.
    ("add-status-open", ADD + ["--field", "Status=Todo"],
     dict({"call.1.json": resolve(), "call.2.json": workflows(), "call.3.json": CREATED, "call.4.json": ADDED,
           "call.5.json": FIELD}, **{"call.%d.json" % n: state("OPEN") for n in range(6, 11)}), 0, "QQMMFQQQQQ",
     "", made([{"field": "Status", "value": "Todo"}]), "can close the new task", None),
    ("add-board-closes", ADD + ["--field", "Status=Done"],
     {"call.1.json": resolve(), "call.2.json": workflows(), "call.3.json": CREATED, "call.4.json": ADDED,
      "call.5.json": FIELD, "call.6.json": state("CLOSED")}, 0, "QQMMFQ", "", made(BOARDED, "CLOSED"),
     "#9 is now CLOSED", None),
    ("add-autoclose-off", ADD + ["--field", "Status=Done"],
     {"call.1.json": resolve(), "call.2.json": workflows(autoclose=False), "call.3.json": CREATED,
      "call.4.json": ADDED, "call.5.json": FIELD}, 0, "QQMMF", "", made(BOARDED), "!can close", None),
    # A stop after Status was sent, or while it was, says the board may close it.
    ("add-field-fails-after-status", ADD + ["--field", "Status=Done"] + AREA,
     {"call.1.json": resolve(), "call.2.json": workflows(), "call.3.json": CREATED, "call.4.json": ADDED,
      "call.5.json": FIELD, "call.6.fail": ""}, 1, "QQMMFF", "", None, None, "may still close #9"),
    ("add-status-fails", ADD + ["--field", "Status=Done"],
     {"call.1.json": resolve(), "call.2.json": workflows(), "call.3.json": CREATED, "call.4.json": ADDED,
      "call.5.fail": ""}, 1, "QQMMF", "", None, None, "may have been set"),
    # Waits the full five seconds; state is null rather than the OPEN it began as.
    ("add-state-unread", ADD + ["--field", "Status=Todo"],
     dict({"call.1.json": resolve(), "call.2.json": workflows(), "call.3.json": CREATED, "call.4.json": ADDED,
           "call.5.json": FIELD}, **{"call.%d.fail" % n: "" for n in range(6, 11)}), 0, "QQMMFQQQQQ", "",
     made([{"field": "Status", "value": "Todo"}], None), "could not read #9's state", None),
    # jq prints a missing number as "null", which would pass for one.
    ("add-no-number", ADD, {"call.1.json": resolve(), "call.2.json": {"data": {"createIssue": {"issue": None}}}},
     1, "QM", "", None, None, "returned no number"),
    ("add-status-cause", ADD + ["--field", "Status=Done", "--dry-run"],
     {"call.1.json": PUB, "call.2.json": workflows()}, 78, "QQ", "", None, None,
     "Setting Status can close the new task"),
    ("close-public-board", CLOSE, {"call.1.json": PUB, "call.2.json": workflows()}, 78, "QQ", "", None, None,
     "that board's Item closed workflow is on"),
    ("close-public-board-ok", CLOSE + ["--public-ok"], dict(CLOSING, **{"call.1.json": PUB,
     "call.2.json": workflows()}), 0, "QQQMQ", "", CLOSED_DONE, "sets #7's Status there, where anyone", None),
    ("close-public-board-off", CLOSE, dict(CLOSING, **{"call.1.json": PUB,
     "call.2.json": workflows(itemclosed=False)}), 0, "QQQMQ", "", CLOSED_DONE, "!anyone can read", None),
    ("close-public-board-unread", CLOSE + ["--dry-run"], {"call.1.json": PUB, "call.2.fail": ""}, 78, "QQ", "",
     None, None, "could not be read"),
    # Off the board, a close changes no item, so there is nothing to look up.
    ("close-off-public-board", CLOSE, dict(CLOSING, **{"call.1.json": resolve(public=True, on_board=False),
     "call.2.json": named("Backlog"), "call.3.json": closed("COMPLETED"), "call.4.json": named("Done")}), 0,
     "QQMQ", "", CLOSED_DONE, "not on board", None),
    # Item closed runs on every board holding the issue, not only the one named.
    ("close-other-public-board", CLOSE, {"call.1.json": resolve(others=ON_9), "call.2.json": workflows()}, 78,
     "QQ", "", None, None, "Refusing to write: board 9 under acme is PUBLIC"),
    ("close-other-public-board-ok", CLOSE + ["--public-ok"], dict(CLOSING, **{"call.1.json": resolve(others=ON_9),
     "call.2.json": workflows()}), 0, "QQQMQ", "", CLOSED_DONE, "board 9 under acme is PUBLIC", None),
    ("close-other-private-board", CLOSE, dict(CLOSING_NOW, **{"call.1.json": resolve(others=[("P9", 9, False,
     "acme")])}), 0, "QQMQ", "", CLOSED_DONE, "!anyone can read", None),
    # An item past a full page may be this board's, and the unread boards may
    # include a public one.
    ("close-cut-public", CLOSE + ["--dry-run"], {"call.1.json": resolve(public=True, on_board=False,
     others=PAGE, total=21), "call.2.json": workflows()}, 78, "QQ", "", None, None,
     "may set its Status on board 5 under acme, if #7 is on it"),
    ("close-cut", CLOSE, {"call.1.json": resolve(on_board=False, others=PAGE, total=21)}, 78, "Q", "", None, None,
     "only 20 were read"),
    ("close-cut-ok", CLOSE + ["--public-ok"], dict(CLOSING_NOW, **{"call.1.json": resolve(on_board=False,
     others=PAGE, total=21)}), 0, "QQMQ", "", {"applied": CLOSED_DONE, "onBoard": None}, "first 20 of its 21",
     None),
    ("close-cut-on-ok", CLOSE + ["--public-ok"], dict(CLOSING_NOW, **{"call.1.json": resolve(others=PAGE[:19],
     total=21)}), 0, "QQMQ", "", CLOSED_DONE, "is on 21 boards and only 20 were read", None),
    # Fewer items than a page and fewer than the total: the rest are on boards
    # this account cannot see, so none of them is public.
    ("close-hidden", CLOSE, dict(CLOSING_NOW, **{"call.1.json": resolve(others=[("P8", 8, False, "acme")],
     total=5)}), 0, "QQMQ", "", CLOSED_DONE, "this account cannot see", None),
    ("close-ownerless", CLOSE, {"call.1.json": resolve(others=[("P9", 9, True, "")])}, 78, "Q", "", None, None,
     "board 9 (owner unknown)"),
]

# A stop once the create is sent says what it may have left: the task it
# created, or that one may exist. Once the call numbered `at` has begun, the
# signal goes to the whole process group, as Ctrl-C would, or with group False
# to the script alone, which then runs its trap when that call returns. A want
# starting with "!" must be absent.
def interrupted(name, args, files, at, wants, group=True):
    d = os.path.join(tmp, name)
    os.mkdir(d)
    for fn, body in files.items():
        with open(os.path.join(d, fn), "w") as fh:
            fh.write(body if isinstance(body, str) else json.dumps(body))
    env = dict(os.environ, PATH=stub + os.pathsep + os.environ["PATH"], HOME=d, SS_CASE=d, TMPDIR=d,
               GH_TASKS_CONFIG=os.path.join(d, "none.conf"))
    p = subprocess.Popen(args, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                         universal_newlines=True, start_new_session=True)
    count = os.path.join(d, "count")
    deadline = time.time() + 20
    while time.time() < deadline and p.poll() is None:
        if os.path.exists(count) and open(count).read().strip() == str(at):
            break
        time.sleep(0.05)
    if p.poll() is not None:
        return "%s: finished before call %d began, exit %s" % (name, at, p.returncode)
    if group:
        os.killpg(p.pid, signal.SIGTERM)
    else:
        os.kill(p.pid, signal.SIGTERM)
    try:
        _, err = p.communicate(timeout=30)
    except subprocess.TimeoutExpired:
        p.kill()
        return "%s: still running after SIGTERM" % name
    bad = []
    if p.returncode != 143:
        bad.append("exit %s, want 143" % p.returncode)
    for want in wants:
        if want.startswith("!") and want[1:] in err:
            bad.append("stderr holds %r: %s" % (want[1:], err.strip()[-300:]))
        elif not want.startswith("!") and want not in err:
            bad.append("stderr lacks %r: %s" % (want, err.strip()[-300:]))
    return ("%s: " % name + "; ".join(bad)) if bad else ""

WAITING = dict({"call.1.json": resolve(), "call.2.json": workflows(), "call.3.json": CREATED,
                "call.4.json": ADDED, "call.5.json": FIELD}, **{"call.%d.json" % n: state("OPEN") for n in range(6, 11)})
INTERRUPTS = [
    # During the wait: every field is set, so no field is named as in flight.
    ("add-interrupted", ADD + ["--field", "Status=Todo"], WAITING, 6,
     ["Task #9 was created", "may still close #9", "!was being set", "!Set the rest with"]),
    # During a field write: Status is set, Area may or may not have landed.
    ("add-interrupted-field", ADD + ["--field", "Status=Todo"] + AREA,
     dict(WAITING, **{"call.6.json": FIELD, "call.6.sleep": "5"}), 6,
     ["'Area' was being set", "Set the rest with: gh_tasks_update.sh 9", "may still close #9"]),
    # During the create: its answer never arrives, so the task may or may not exist.
    ("add-interrupted-create", ADD + AREA, {"call.1.json": resolve(), "call.2.json": CREATED, "call.2.sleep": "5"},
     2, ["may have been created in o/r", "Check o/r before running this again"]),
    # The create answers after the signal, so the report reads the number from it.
    ("add-interrupted-answered", ADD + AREA, {"call.1.json": resolve(), "call.2.json": CREATED,
     "call.2.sleep": "2"}, 2, ["Task #9 was created", "Set the rest with: gh_tasks_update.sh 9"], False),
]

def run(cases):
    bad = []
    for name, args, files, want_rc, want_calls, want_sent, want_done, want_warn, want_err in cases:
        d = os.path.join(tmp, name)
        os.mkdir(d)
        for fn, body in files.items():
            with open(os.path.join(d, fn), "w") as fh:
                fh.write(body if isinstance(body, str) else json.dumps(body))
        env = dict(os.environ, PATH=stub + os.pathsep + os.environ["PATH"], HOME=d, SS_CASE=d,
                   GH_TASKS_CONFIG=os.path.join(d, "none.conf"))
        try:
            p = subprocess.run(args, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               universal_newlines=True, timeout=30)
        except subprocess.TimeoutExpired:
            bad.append("%s: still running after 30s" % name)
            continue
        def read(fn):
            path = os.path.join(d, fn)
            return open(path).read() if os.path.exists(path) else ""
        if p.returncode != want_rc:
            bad.append("%s: exit %s, want %s: %s" % (name, p.returncode, want_rc, p.stderr.strip()[-300:]))
        if read("calls") != want_calls:
            bad.append("%s: calls %r, want %r" % (name, read("calls"), want_calls))
        if read("sent") != want_sent:
            bad.append("%s: sent %r, want %r" % (name, read("sent"), want_sent))
        if want_err is not None and want_err not in p.stderr:
            bad.append("%s: stderr lacks %r: %s" % (name, want_err, p.stderr.strip()[-300:]))
        if want_rc == 77 and "preview feature" in p.stderr:
            bad.append("%s: a missing scope is blamed on the preview feature" % name)
        if want_done is None:
            continue
        try:
            out = json.loads(p.stdout)
        except ValueError:
            bad.append("%s: output is not JSON: %r" % (name, p.stdout[:200]))
            continue
        if isinstance(want_done, dict):
            for key, want in want_done.items():
                if out.get(key) != want:
                    bad.append("%s: %s %r, want %r" % (name, key, out.get(key), want))
        else:
            done = out.get("planned" if "--dry-run" in args else "applied")
            if done != want_done:
                bad.append("%s: %r, want %r" % (name, done, want_done))
        absent = bool(want_warn) and want_warn.startswith("!")
        needle = want_warn[1:] if absent else want_warn
        warned = [w for w in out.get("warnings", []) if needle and needle in w]
        if (bool(needle) and not absent) != bool(warned):
            bad.append("%s: warnings %r" % (name, out.get("warnings")))
    return "; ".join(bad) or "ok"
print(run(CASES))
guard = [r for r in [run(GUARD_CASES)] + [interrupted(*c) for c in INTERRUPTS] if r and r != "ok"]
print("; ".join(guard) or "ok")
SETSTATUS_PY
  ss_got="$(python3 "$ss_tmp/setstatus.py" "$ss_tmp" 2>&1)"
  rm -rf "$ss_tmp"
  if [[ "$(printf '%s\n' "$ss_got" | sed -n 1p)" == ok ]]; then
    pass "status set   only an open status is set, a closing one names its close, and a close reports the status"
  else
    fail "status set   gh_tasks_update.sh --status misbehaved: $(printf '%s\n' "$ss_got" | sed -n 1p)"
  fi
  # A crash prints neither line, so the second check fails too rather than
  # passing on a missing line.
  if [[ "$ss_got" == *$'\n'* && "$(printf '%s\n' "$ss_got" | sed -n 2p)" == ok \
        && "$(printf '%s\n' "$ss_got" | wc -l | tr -d ' ')" -eq 2 ]]; then
    pass "board guard  adding and closing judge board fields by the board, and an add on an Auto-close board waits"
  else
    fail "board guard  gh_tasks_add.sh or gh_tasks_close.sh misbehaved: $(printf '%s\n' "$ss_got" | sed -n '2,$p')"
  fi
fi

# The central invariant of the plugin layout: a SKILL.md must name its scripts
# by bare name only. `bin/` is on the Bash tool's PATH, so the bare name is what
# runs and what the permission rules approve; a path-qualified call prompts even
# though the script is pre-approved, and `${CLAUDE_PLUGIN_ROOT}` is rejected
# outright ("Error: Contains expansion") rather than expanded.
# The tilde is bracketed so shellcheck does not read it as a path (SC2088);
# `[~]` and `~` are the same character class to grep.
#
# The path alternation is built from what plugin/bin/ actually ships, so it
# cannot fall behind a rename and does not need a list kept in step. Any path
# component before a shipped basename fails: bin/, plugin/bin/, ../bin/, an
# absolute path. The previous pattern enumerated three historical spellings
# (~/.claude/skills, scripts/, and the expansion) and so missed every spelling
# that consolidating to a single bin/ made the likely one to write.
shipped_re=$(cd plugin/bin && ls ./*.sh 2>/dev/null | sed 's|^\./||; s|\.sh$||' | paste -sd'|' -)
[[ -n "$shipped_re" ]] || fail "skill paths  plugin/bin/ ships nothing, so the path check would pass vacuously"
pathrefs=$(grep -nE "[~]/\.claude/skills/|\\\$\{CLAUDE_PLUGIN_ROOT\}|[A-Za-z0-9_.~/-]+/($shipped_re)\.sh" \
  plugin/skills/*/SKILL.md 2>/dev/null | grep -Ev 'never|NOT|not resolve|passes through' || true)
[[ -z "$pathrefs" ]] && pass "skill paths  no SKILL.md names a script by path" || {
  fail "a SKILL.md references a script by path (breaks one install route):"
  printf '%s\n' "$pathrefs" | sed 's/^/        /'
}

# Every refusal slug the mutation-test worktree script can print must be
# asserted in its acceptance suite. Three separate review rounds found a guard
# that could be deleted with the suite still green, and twice the cause was two
# guards SHARING a slug so no assertion could tell them apart. That is a
# mechanical property, so it gets a mechanical check rather than more careful
# reading.
if out=$(python3 - <<'PY' 2>&1
import re, sys
suite = open('scripts/mutation-test-acceptance.sh').read()
# Per SCRIPT, not pooled: two scripts may legitimately both refuse with
# 'missing-dependency', but within one script a slug used twice is two guards
# no assertion can tell apart.
scripts = {
    'plugin/bin/mutation_test_worktree.sh': {
        'missing-dependency': 'requires git/mktemp/sed to be absent from PATH',
        'tmpdir':             'requires mktemp -d to fail',
        'git-failed':         'requires git status to fail on a valid repository',
        'worktree-add':       'requires git worktree add to fail after all preflights pass',
        'unresolvable-repo':  'requires a directory that exists but cannot be cd-ed into',
        'unresolvable-toplevel': 'requires rev-parse --show-toplevel to name an uncd-able path',
    },
    'plugin/bin/mutation_test_changed_lines.sh': {
        'missing-dependency': 'requires awk/sort to be absent from PATH',
        'unreadable-diff':    'requires a file that exists but cannot be read',
    },
}
# (script, slug) pairs, NOT a pooled set of slug names. Six slugs occur in more
# than one script, so a pooled set meant deleting one script's assertion stayed
# invisible while another script's assertion supplied the same name — the check
# claimed 'per script' while only its left-hand side was.
HELPERS = {
    'expect':    'mutation_test_worktree.sh',
    'cl_expect': 'mutation_test_changed_lines.sh',
}
bad, total, cov = [], 0, 0
asserted = set()
# Matches the CALL SHAPE (`helper <code> <slug> "message"`), not names ending in
# `expect`. The narrower pattern could not see a helper called anything else, so
# renaming one made its assertions vanish from the tally without the complaint
# below ever firing — the guard was unreachable for exactly the case it names.
for helper, slug in re.findall(r'\b([a-z_]+) \d+ ([a-z][a-z0-9-]*) "', suite):
    if helper not in HELPERS:
        bad.append(f'the suite uses an assertion helper {helper!r} this check does not '
                   'know, so its assertions cannot be attributed to a script; add it to HELPERS')
        continue
    asserted.add((HELPERS[helper], slug))
# Inline assertions match the script-prefixed refusal line, which attributes
# itself.
for script, slug in re.findall(r"(mutation_test_[a-z_]+): refused: ([a-z][a-z0-9-]*)", suite):
    asserted.add((script + '.sh', slug))
for path, unreachable in sorted(scripts.items()):
    src = open(path).read()
    calls = re.findall(r'\brefuse ([a-z][a-z0-9-]*) ', src)
    slugs = set(calls)
    total += len(slugs)
    name = path.split('/')[-1]
    cov += len(slugs - set(unreachable))
    for g in sorted({c for c in calls if calls.count(c) > 1}):
        bad.append(f'{name}: slug {g!r} is used at {calls.count(g)} call sites; '
                   'give each guarded case its own or no assertion can tell them apart')
    mine = {g for (sc, g) in asserted if sc == name}
    for g in sorted(slugs - mine - set(unreachable)):
        bad.append(f'{name}: slug {g!r} is never asserted in the acceptance suite')
    for g in sorted(set(unreachable) & mine):
        bad.append(f'{name}: slug {g!r} is listed unreachable but the suite asserts it')
    for g in sorted(set(unreachable) - slugs):
        bad.append(f'{name}: slug {g!r} is listed unreachable but the script no longer prints it')
# A slug the suite asserts that NO script prints means a guard was deleted and
# the assertion is dead rather than failing.
every = set()
for path in scripts:
    n = path.split('/')[-1]
    every |= {(n, g) for g in re.findall(r'\brefuse ([a-z][a-z0-9-]*) ', open(path).read())}
for sc, g in sorted(asserted):
    if (sc, g) not in every:
        bad.append(f'the suite asserts {g!r} for {sc}, which that script never prints')
if bad:
    print('\n'.join(bad)); sys.exit(1)
print(f'{total} slug(s) across {len(scripts)} script(s), {cov} asserted, {total-cov} unreachable by construction')
PY
); then
  pass "refusal slugs  $out"
else
  fail "mutation-test refusal slugs and assertions disagree:"; printf '%s\n' "$out" | sed 's/^/        /'
fi

# Every script name mentioned in the docs must be a script that exists. A rename
# otherwise leaves working prose pointing at a command that is not on PATH, and
# the check above only covers SKILL.md — which is exactly how CLAUDE.md kept
# naming parse_comments.sh after it became pr_review_parse_comments.sh.
# CHANGELOG.md is exempt: it is a record of what happened, so naming a script
# that was since renamed or withdrawn is the entry doing its job.
if out=$(python3 - <<'PY' 2>&1
import glob, os, re, sys
# Includes bin/lib/, unlike the allowlist check above: that one asks which
# scripts need a permission rule, and a sourced helper needs none. This one asks
# whether a name in the docs refers to a file that ships, and the helper does.
shipped = {os.path.basename(p) for p in
           glob.glob('plugin/bin/*.sh') + glob.glob('plugin/bin/lib/*.sh')}
# The repo's own tooling, named in docs but never on a skill's PATH.
own = {'validate.sh', 'pre-commit.sh', 'mutation-test-acceptance.sh',
       'install-acceptance.sh', 'check-install-drift.sh'}
bad = []
docs = (glob.glob('*.md') + glob.glob('plugin/skills/*/SKILL.md')
        + glob.glob('docs/**/*.md', recursive=True))
for md in sorted(d for d in docs if os.path.basename(d) != 'CHANGELOG.md'):
    for n, line in enumerate(open(md), 1):
        for name in re.findall(r'\b[A-Za-z0-9_.-]+\.sh\b', line):
            if name not in shipped and name not in own:
                bad.append(f'{md}:{n}: {name}')
if bad:
    print('\n'.join(bad)); sys.exit(1)
PY
); then
  pass "doc scripts every *.sh named in the docs actually ships"
else
  fail "docs name a script that does not exist (stale after a rename?):"
  printf '%s\n' "$out" | sed 's/^/        /'
fi

# --------------------------------------------------------------------------
section "Hygiene (this repo is public)"
# --------------------------------------------------------------------------
# These three scans exist because the repo is public, so what matters is what
# git would let you COMMIT — not what happens to be on disk. Walking the
# filesystem reported a leak from a directory excluded via .git/info/exclude,
# which can never reach anyone; it also skips a file someone gitignored and
# then force-added, which can. `ls-files -c -o --exclude-standard` is exactly
# the set that can travel.
publishable() { git ls-files -c -o --exclude-standard -z 2>/dev/null; }

# Both file-content scans below read a file through THIS function and nothing
# else, so the `--` that keeps a dash-named file readable exists in exactly one
# place — which is what lets the canary underneath it mean something.
scan_file() {
  # A SYMLINK's publishable content is its LINK TEXT -- that is the blob git
  # stores -- but grep follows the link and scans whatever is at the other end,
  # or nothing at all when the target is absent, an exit 2 the 2>/dev/null then
  # hides. So a tracked `notes.md -> /home/someone/private` passed both scans
  # clean while shipping that path. Scan the link text instead, in the same
  # path:line:match shape the callers expect.
  if [[ -L "$2" ]]; then
    # `--` here for the same reason as on the grep below: without it a symlink
    # named -notes.md is read as options, which is the exact hole this whole
    # function exists to close.
    local link; link=$(readlink -- "$2")
    printf '%s' "$link" | grep -qE "$1" 2>/dev/null && printf '%s:1:%s\n' "$2" "$link"
    return
  fi
  grep -EnH "$1" -- "$2" 2>/dev/null
}

# Positive control for the two file-content scans below. The cruft scan greps a
# stream of names on stdin and takes no file operand, so it is not covered here.
# A tracked file whose name starts with a dash was silently exempt until grep
# was given `--`. GNU grep reads `-probe.md` as options and dies with `invalid
# option -- 'p'` and exit 2, which the `2>/dev/null` then swallows, so the file
# is never opened and the scan reports nothing — indistinguishable from a clean
# file. Verified against GNU grep 3.11, which is what scripts here actually get.
#
# The canary calls scan_file, so dropping `--` from the one implementation turns
# it red. An earlier version inlined its own `grep ... --` and so tested only
# that the local grep honours `--`, which would have stayed green while both
# scans skipped the file. It also ASSERTS ON OUTPUT rather than exit status:
# greps disagree about what to return for an operand they could not open — GNU
# grep exits 2, ugrep exits 0 having matched nothing — but none of them prints a
# matching line from a file it never read.
# An empty path would put every canary at the filesystem root: no set -e.
dashprobe=$(mktemp -d "${TMPDIR:-/tmp}/vdash.XXXXXX") \
  || { echo "validate.sh: cannot create a temporary directory under ${TMPDIR:-/tmp}" >&2; exit 1; }
printf 'x /home/someone/secret\n' > "$dashprobe/-probe.md"
# cd in and use the BARE relative name. An absolute path begins with '/', so
# grep never sees a leading dash and the canary would pass either way — which
# is exactly what it did on the first attempt. `git ls-files` emits relative
# paths, so this is the shape the scans below actually pass.
dashhit=$( cd "$dashprobe" && scan_file '/home/' '-probe.md' )
if [[ -n "$dashhit" ]]; then
  pass "scan canary  the hygiene scans still read a leading-dash filename"
else
  fail "scan_file cannot read a leading-dash filename — both hygiene scans would skip it"
fi
# Second canary, same reasoning: the link points at a path that does NOT exist,
# so a scan that dereferences it finds nothing and reports the file clean.
ln -s /home/someone/private-notes.md "$dashprobe/linked.md"
linkhit=$( cd "$dashprobe" && scan_file '/home/' 'linked.md' )
if [[ -n "$linkhit" ]]; then
  pass "scan canary  a symlink is scanned by its link text, which is what git commits"
else
  fail "scan_file follows symlinks — a tracked link to a personal path would ship unseen"
fi
# Both hazards at once: a symlink whose NAME also starts with a dash. readlink
# needs its own `--`; the grep's is no help on this branch.
ln -s /home/someone/private-notes.md "$dashprobe/-linked.md"
dashlinkhit=$( cd "$dashprobe" && scan_file '/home/' '-linked.md' )
if [[ -n "$dashlinkhit" ]]; then
  pass "scan canary  a dash-named symlink is scanned too"
else
  fail "readlink drops a leading-dash symlink — it would ship unseen"
fi
rm -rf "$dashprobe"

cruft=$(publishable | tr '\0' '\n' | grep -E '(^|/)(\.DS_Store|__MACOSX)$' || true)
[[ -z "$cruft" ]] && pass "no macOS cruft" || { fail "macOS cruft committed:"; printf '%s\n' "$cruft" | sed 's/^/        /'; }

# Personal absolute paths. This script names the patterns, so exclude itself.
# Exclusions are by PATH, not a `grep -v` on the output: that tests the whole
# matched LINE, so a real hit is dropped whenever its text happens to contain
# the filter string. That is not hypothetical — it is how a search of this repo
# for `mapfile` came back empty, the one hit being on a line that itself reads
# `-not -path './.git/*'`.
# Self-exclusion is an ANCHORED filter on the path, not `--exclude=validate.sh`:
# GNU grep lets --include win over --exclude when a file matches both, so the
# --exclude is silently inert here.
markers=$(publishable | while IFS= read -r -d '' f; do
    # Leading '(' on every case pattern below: bash 3.2 scans $( ) for the
    # matching paren, so an unbalanced pattern ends the substitution early and
    # the script dies at the ';;'. macOS ships bash 3.2, and CI runs there.
    case $f in (scripts/validate.sh) continue ;; esac
    case $f in (*.md|*.sh|*.js|*.json|*.env) : ;; (*) continue ;; esac
    scan_file '/home/|/Users/|~/Sandbox' "$f" >/dev/null && printf '%s\n' "$f"
  done || true)
[[ -z "$markers" ]] && pass "no personal absolute paths" || { fail "personal paths found in:"; printf '%s\n' "$markers" | sed 's/^/        /'; }

# Credential shapes — placeholders like 'sk-lf-...' must not become real keys.
# Same anchored self-exclusion. `-n` puts the matched text in the output, so an
# unanchored `grep -v` would test the line CONTENT and drop real hits.
secrets=$(publishable | while IFS= read -r -d '' f; do
    case $f in (scripts/validate.sh) continue ;; esac
    case $f in (*.md|*.sh|*.js|*.json|*.env) : ;; (*) continue ;; esac
    scan_file 'sk-lf-[A-Za-z0-9]{8,}|pk-lf-[A-Za-z0-9]{8,}|gh[pousr]_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}' "$f"
  done || true)
[[ -z "$secrets" ]] && pass "no credential-shaped strings" || { fail "possible secret:"; printf '%s\n' "$secrets" | sed 's/^/        /'; }

# --------------------------------------------------------------------------
if [[ "$QUICK" == false ]]; then
section "Mutation-test acceptance (behaviour, not spelling)"
# --------------------------------------------------------------------------
  # Everything above this line is syntactic but for a few small output checks.
  # This and the install suite below run an artifact and assert on what it does,
  # rather than on how it is spelled. This one builds a repository designed to
  # break a mutation runner -- colliding paths, a space, a symlink, and a test
  # command wired to an absolute path the way an editable install is -- and
  # checks the worktree foundation refuses each one.
  if out=$(./scripts/mutation-test-acceptance.sh 2>&1); then
    printf '%s\n' "$out" | grep -E '^  (ok|FAIL)' | sed 's/^  /  /'
    pass "acceptance  $(printf '%s' "$out" | sed -n 's/^PASS — \([0-9]*\).*/\1/p') behavioural assertion(s)"
  else
    fail "mutation-test acceptance suite failed:"
    printf '%s\n' "$out" | sed 's/^/        /'
  fi

# --------------------------------------------------------------------------
section "Install acceptance (behaviour, not spelling)"
# --------------------------------------------------------------------------
  # lunar_install.sh writes ~/.claude/settings.json, so a wrong insertion costs
  # the user the file that governs what the agent may run. Its own answer to
  # that is to verify its edit against the original before replacing anything,
  # and the last four cases here break the insertion to prove that check fires
  # rather than decorating the script. Every case runs against a throwaway
  # HOME, which is what lets it run unguarded here and in CI.
  if out=$(./scripts/install-acceptance.sh 2>&1); then
    printf '%s\n' "$out" | grep -E '^  (ok|FAIL)' | sed 's/^  /  /'
    pass "acceptance  $(printf '%s' "$out" | sed -n 's/^PASS — \([0-9]*\).*/\1/p') behavioural assertion(s)"
  else
    fail "install acceptance suite failed:"
    printf '%s\n' "$out" | sed 's/^/        /'
  fi
fi

# --------------------------------------------------------------------------
printf '\n%s' "$B"
if [[ $fails -eq 0 ]]; then printf '%sPASS%s' "$G" "$N"; else printf '%sFAIL%s' "$R" "$N"; fi
printf '%s — %d failure(s), %d warning(s)\n\n' "$N" "$fails" "$warns"
exit $(( fails > 0 ? 1 : 0 ))
