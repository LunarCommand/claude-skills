#!/usr/bin/env bash
# Closes one task: a note first, then the close itself with a reason.
# Usage: gh_tasks_close.sh <issue_number> [--reason completed|not-planned|duplicate]
#                          [--duplicate-of N] [--note "text"]
#                          [--repo owner/name] [--owner login --number N]
#                          [--dry-run] [--public-ok]
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: gh_tasks_close.sh <issue_number> [options]

Closes one task and prints what it did as JSON. A note is posted before the
close, so the reason sits in the task's history and not only in its state.

Options:
  --reason <reason>      completed (default), not-planned or duplicate
  --duplicate-of N       the task this one duplicates; implies, and is required
                         by, --reason duplicate
  --note "text"          append a comment, posted before the close
  --repo owner/name      the repository holding the task (default: the current
                         one), which is also the repository the board is found
                         for
  --owner login          board owner, skipping discovery
  --number N             board number, skipping discovery
  --dry-run              resolve and print what would be sent, writing nothing
  --public-ok            permit writing to a PUBLIC repository or board
  -h, --help             this text

Closing is the one operation here with no undo: reopening is not implemented,
so a task closed by mistake has to be reopened by hand. Run --dry-run first if
the issue number came from anywhere but the user.

An already-closed task is refused rather than closed again, which would rewrite
the reason someone else had already settled on.

GitHub gives a closed issue the status matching its reason: Done, Not planned
or Duplicate. The output reports the issue's status before and after, and a
status that could not be read is a warning, never a failed close.

This writes nothing to the task's board fields itself. GitHub's "Item closed"
workflow, on by default, sets Status when an issue closes, on every board
holding it. On a PUBLIC board that value is world-readable, so a close needs
--public-ok when any public board holding the task has the workflow on, or
does not show that it is off. A task on more boards than were read needs it
too. On a board without the workflow, a field that tracks state wants setting
with gh_tasks_update.sh, which this does not guess at.
USAGE
}

# --help is answered before the dependency preflight below: what the script does
# and what it needs are exactly what a reader without the tool installed is
# asking for, so exiting 127 at them is the one moment help is least useful.
# The leading `(` on the pattern is for bash 3.2, which macOS still ships.
for arg in "$@"; do
  case "$arg" in (-h|--help) usage; exit 0 ;; esac
done

_lib="$(dirname "${BASH_SOURCE[0]}")/lib/gh_tasks_lib.sh"
if [[ -r "$_lib" ]]; then
  # shellcheck source=lib/gh_tasks_lib.sh
  . "$_lib"
else
  echo "Missing required file: $_lib" >&2
  echo "  This plugin install is incomplete; reinstall lunar." >&2
  exit 127
fi
gh_tasks_preflight
trap 'gh_tasks_cleanup' EXIT
trap 'gh_tasks_cleanup; exit 130' INT
trap 'gh_tasks_cleanup; exit 143' TERM

ISSUE=""
REPO=""
LOGIN=""
NUMBER=""
NOTE=""
REASON=""
DUP=""
DRY=0
PUBLIC_OK=0

# Read by gh_tasks_need_value: a flag written where a value belongs is refused
# rather than consumed as that value.
GH_TASKS_FLAGS="--reason --duplicate-of --note --repo --owner --number --dry-run --public-ok"

while [[ $# -gt 0 ]]; do
  case "$1" in
    (--reason)       gh_tasks_need_value --reason $# "${2:-}" "$GH_TASKS_FLAGS"; REASON="$2"; shift 2 ;;
    (--duplicate-of) gh_tasks_need_value --duplicate-of $# "${2:-}" "$GH_TASKS_FLAGS"; DUP="$2"; shift 2 ;;
    (--note)         gh_tasks_need_value --note $# "${2:-}" "$GH_TASKS_FLAGS"; NOTE="$2"; shift 2 ;;
    (--repo)         gh_tasks_need_value --repo $# "${2:-}" "$GH_TASKS_FLAGS"; REPO="$2"; shift 2 ;;
    (--owner)        gh_tasks_need_value --owner $# "${2:-}" "$GH_TASKS_FLAGS"; LOGIN="$2"; shift 2 ;;
    (--number)       gh_tasks_need_value --number $# "${2:-}" "$GH_TASKS_FLAGS"; NUMBER="$2"; shift 2 ;;
    (--dry-run)      DRY=1; shift ;;
    (--public-ok)    PUBLIC_OK=1; shift ;;
    (-*) echo "Error: unrecognised argument '$1'" >&2; usage >&2; exit 1 ;;
    (*)
      if [[ -n "$ISSUE" ]]; then
        echo "Error: more than one issue number given: $ISSUE and $1" >&2
        exit 1
      fi
      ISSUE="$1"; shift ;;
  esac
done

if [[ -z "$ISSUE" ]]; then
  usage >&2
  exit 1
fi
if ! [[ "$ISSUE" =~ ^[1-9][0-9]*$ ]]; then
  echo "Error: issue number must be a number with no leading zeros, got: $ISSUE" >&2
  exit 1
fi

# --duplicate-of carries the reason, so naming both is only ever a contradiction
# to refuse, and a duplicate with nothing to point at loses the one fact that
# makes the reason worth recording.
[[ -n "$DUP" && -z "$REASON" ]] && REASON=duplicate
[[ -n "$REASON" ]] || REASON=completed
if [[ -n "$DUP" && "$REASON" != "duplicate" ]]; then
  echo "Error: --duplicate-of goes with --reason duplicate, not $REASON." >&2
  exit 1
fi
if [[ "$REASON" == "duplicate" && -z "$DUP" ]]; then
  echo "Error: --reason duplicate needs the task it duplicates: --duplicate-of N" >&2
  exit 1
fi
case "$REASON" in
  (completed)   STATE_REASON=COMPLETED ;;
  (not-planned) STATE_REASON=NOT_PLANNED ;;
  (duplicate)   STATE_REASON=DUPLICATE ;;
  (*)
    echo "Error: --reason must be completed, not-planned or duplicate, got: $REASON" >&2
    exit 1 ;;
esac
if [[ -n "$DUP" ]] && ! [[ "$DUP" =~ ^[1-9][0-9]*$ ]]; then
  echo "Error: --duplicate-of must be an issue number with no leading zeros, got: $DUP" >&2
  exit 1
fi
if [[ -n "$DUP" && "$DUP" == "$ISSUE" ]]; then
  echo "Error: a task cannot duplicate itself." >&2
  exit 1
fi
if { [[ -n "$LOGIN" ]] && [[ -z "$NUMBER" ]]; } || { [[ -z "$LOGIN" ]] && [[ -n "$NUMBER" ]]; }; then
  echo "Error: --owner and --number go together." >&2
  exit 1
fi

[[ -n "$REPO" ]] || REPO="$(gh_tasks_detect_repo)"
if ! [[ "$REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
  echo "Error: repo must be <owner>/<name>, got: $REPO" >&2
  exit 1
fi

DECLARED=unspecified
SOURCE=explicit
if [[ -z "$LOGIN" ]]; then
  # See gh_tasks_board.sh: the assignment has to carry the status, because a
  # `read` in front of the substitution would swallow a non-zero exit.
  DISCOVERED="$(gh_tasks_discover "$REPO")" || exit $?
  IFS=$'\t' read -r LOGIN NUMBER DECLARED SOURCE <<<"$DISCOVERED"
fi
if ! [[ "$NUMBER" =~ ^[1-9][0-9]*$ ]]; then
  echo "Error: board number must be a number with no leading zeros, got: $NUMBER" >&2
  exit 1
fi
if ! [[ "$LOGIN" =~ ^[A-Za-z0-9-]{1,39}$ ]]; then
  echo "Error: board owner must be a GitHub login, got: $LOGIN" >&2
  exit 1
fi

RESOLVE_STATUS=0
RESOLVED="$(gh_tasks_resolve "$LOGIN" "$NUMBER" "$REPO" "$ISSUE")" || RESOLVE_STATUS=$?
if [[ "$RESOLVE_STATUS" -ne 0 ]]; then
  if [[ "$RESOLVE_STATUS" -eq 44 ]]; then
    case "$(gh_tasks_resolve_blame "$LOGIN" "$NUMBER" "$REPO")" in
      (repo)  echo "  There is no repository $REPO, or no access to it." >&2 ;;
      (board) gh_tasks_board_origin "$SOURCE" "$LOGIN" "$NUMBER" "$REPO" ;;
      (issue) echo "  $REPO has no issue #$ISSUE." >&2 ;;
    esac
  fi
  exit "$RESOLVE_STATUS"
fi

ISSUE_ID="$(gh_tasks_resolved "$RESOLVED" ISSUEID)"
if [[ -z "$ISSUE_ID" ]]; then
  echo "Error: $REPO has no issue #$ISSUE." >&2
  exit 44
fi
ITEM_ID="$(gh_tasks_resolved "$RESOLVED" ITEM)"
VIS="$(gh_tasks_resolved "$RESOLVED" REPOVIS)"
STATE="$(gh_tasks_resolved "$RESOLVED" ISSUESTATE)"
B_TITLE="$(gh_tasks_resolved "$RESOLVED" BOARDTITLE)"
B_URL="$(gh_tasks_resolved "$RESOLVED" BOARDURL)"
I_URL="$(gh_tasks_resolved "$RESOLVED" ISSUEURL)"
I_TITLE="$(gh_tasks_resolved "$RESOLVED" ISSUETITLE)"
B_PUBLIC="$(gh_tasks_resolved "$RESOLVED" BOARDPUBLIC)"
PROJECT_ID="$(gh_tasks_resolved "$RESOLVED" PROJECT)"
ITEMS_TOTAL="$(gh_tasks_resolved "$RESOLVED" ITEMSTOTAL)"
BOARD_ITEMS="$(printf '%s\n' "$RESOLVED" | awk -F'\t' '$1 == "BOARDITEM"')"
ITEMS_READ="$(printf '%s' "$BOARD_ITEMS" | awk 'END { print NR }')"
# A page that came back full may have left items unread. One that came back
# short of the total left out items on boards this account cannot see, and a
# public board is visible to everyone, so those are not public.
ITEMS_CUT=0
ITEMS_HIDDEN=0
if [[ "${ITEMS_TOTAL:-0}" -gt "$ITEMS_READ" ]]; then
  if [[ "$ITEMS_READ" -ge "$GH_TASKS_ITEMS_PAGE" ]]; then ITEMS_CUT=1; else ITEMS_HIDDEN=1; fi
fi

WARNINGS=""
add_warning() {
  [[ -n "$WARNINGS" ]] && WARNINGS="$WARNINGS,"
  WARNINGS="$WARNINGS$(gh_tasks_json_string "$1")"
}

[[ "$VIS" == "INTERNAL" ]] && add_warning "$REPO is INTERNAL, so this task is visible to everyone in the enterprise"
if [[ -z "$ITEM_ID" && "$ITEMS_CUT" -eq 1 ]]; then
  add_warning "issue #$ISSUE was not among the first $ITEMS_READ of its $ITEMS_TOTAL board items, so whether it is on board $NUMBER under $LOGIN is unknown"
elif [[ -z "$ITEM_ID" ]]; then
  add_warning "issue #$ISSUE is not on board $NUMBER under $LOGIN, so closing it changes no item there"
fi
[[ "$ITEMS_HIDDEN" -eq 1 ]] \
  && add_warning "GitHub showed $ITEMS_READ of #$ISSUE's $ITEMS_TOTAL board items; the rest are on boards this account cannot see"

# GitHub's "Item closed" workflow sets an item's Status when its issue closes,
# on every board holding the issue, so a close writes a world-readable field on
# each public board where the workflow is on. Each such board adds a line said
# ahead of a refusal, and a warning for when --public-ok lets the close through.
FIELD_WRITE=0
G_BOARD="board $NUMBER under $LOGIN"
CLOSE_CAUSE=""
# $3 is "maybe" when the issue may not be on the board at all.
item_closed_on() {
  local label="board $2 under $1" answer line verb=sets if_on=""
  if [[ "${3:-}" == maybe ]]; then
    verb="may set"
    if_on=", if #$ISSUE is on it"
  fi
  if [[ -z "$1" ]]; then
    label="board $2 (owner unknown)"
    answer=ownerless
  else
    # stdin is the board list the caller loops over.
    answer="$(gh_tasks_board_workflow "$1" "$2" "item closed" </dev/null)"
  fi
  [[ "$answer" == false ]] && return 0
  case "$answer" in
    (true)
      line="Closing #$ISSUE $verb its Status on $label$if_on: that board's Item closed workflow is on."
      add_warning "$label is PUBLIC and its Item closed workflow is on, so this close $verb #$ISSUE's Status there$if_on, where anyone can read it" ;;
    (unknown)
      line="Closing #$ISSUE may set its Status on $label$if_on: its workflow list does not show whether Item closed is on."
      add_warning "$label is PUBLIC and its workflow list does not show whether Item closed is on, so this close may set #$ISSUE's Status there$if_on, where anyone can read it" ;;
    (ownerless)
      line="Closing #$ISSUE may set its Status on $label: GitHub did not say who owns it, so its workflows could not be checked."
      add_warning "$label is PUBLIC and its workflows could not be checked, so this close may set #$ISSUE's Status there, where anyone can read it" ;;
    (*)
      line="Closing #$ISSUE may set its Status on $label$if_on: its workflows could not be read, so whether Item closed is on is unknown; a retry may settle it."
      add_warning "$label is PUBLIC and its workflows could not be read, so this close may set #$ISSUE's Status there$if_on, where anyone can read it" ;;
  esac
  [[ "$FIELD_WRITE" -eq 1 ]] || G_BOARD="$label"
  FIELD_WRITE=1
  [[ -n "$CLOSE_CAUSE" ]] && CLOSE_CAUSE="$CLOSE_CAUSE"$'\n'
  CLOSE_CAUSE="$CLOSE_CAUSE$line"
}
if [[ "$STATE" == OPEN ]]; then
  # An item past the ones read may be this board's.
  if [[ "$B_PUBLIC" == true && -n "$ITEM_ID" ]]; then
    item_closed_on "$LOGIN" "$NUMBER"
  elif [[ "$B_PUBLIC" == true && "$ITEMS_CUT" -eq 1 ]]; then
    item_closed_on "$LOGIN" "$NUMBER" maybe
  fi
  while IFS=$'\t' read -r _ pid pub num owner; do
    [[ -n "$pid" && "$pid" != "$PROJECT_ID" && "$pub" == true ]] || continue
    item_closed_on "$owner" "$num"
  done <<<"$BOARD_ITEMS"
fi
G_PUBLIC="$B_PUBLIC"
[[ "$FIELD_WRITE" -eq 1 ]] && G_PUBLIC=true
gh_tasks_write_guard "$DECLARED" "$VIS" "$REPO" "$G_PUBLIC" 1 "$FIELD_WRITE" "$PUBLIC_OK" \
  "$G_BOARD" "$CLOSE_CAUSE"

# The boards past the ones read could include a public one, and a list cut
# short never counts as showing none.
if [[ "$STATE" == OPEN && "$ITEMS_CUT" -eq 1 ]]; then
  if [[ "$PUBLIC_OK" != 1 ]]; then
    echo "Refusing to write: #$ISSUE is on $ITEMS_TOTAL boards and only $ITEMS_READ were read, so closing it may set its Status on a PUBLIC one through its Item closed workflow." >&2
    echo "  Pass --public-ok to close it anyway." >&2
    exit 78
  fi
  add_warning "#$ISSUE is on $ITEMS_TOTAL boards and only $ITEMS_READ were read, so this close may set its Status on a PUBLIC one"
fi

if [[ "$STATE" == "CLOSED" ]]; then
  echo "Error: issue #$ISSUE is already closed, so nothing was changed." >&2
  echo "  Its reason is whatever it was closed with; this cannot rewrite it." >&2
  exit 1
fi

DUP_ID=""
if [[ -n "$DUP" ]]; then
  DSTATUS=0
  DUP_ID="$(gh_tasks_api -f owner="${REPO%%/*}" -f name="${REPO#*/}" -F num="$DUP" \
    -f query='query($owner: String!, $name: String!, $num: Int!) {
      repository(owner: $owner, name: $name) { issue(number: $num) { id } }
    }' --jq '.data.repository.issue.id // ""')" || DSTATUS=$?
  # gh has already named the number it could not resolve; this says which
  # lookup wanted it.
  if [[ "$DSTATUS" -eq 44 ]]; then
    echo "  $REPO has no issue #$DUP for this to duplicate." >&2
    exit 44
  fi
  [[ "$DSTATUS" -eq 0 ]] || exit "$DSTATUS"
  if [[ -z "$DUP_ID" ]]; then
    echo "Error: $REPO has no issue #$DUP for this to duplicate." >&2
    exit 44
  fi
fi

# Prints the issue's own status name as JSON, null when it has none. Issue
# statuses are a preview feature, so a caller treats a failed read as a gap in
# the report rather than as a failed close.
status_now() {
  gh_tasks_api -f owner="${REPO%%/*}" -f name="${REPO#*/}" -F num="$ISSUE" \
    -f query='query($owner: String!, $name: String!, $num: Int!) {
      repository(owner: $owner, name: $name) { issue(number: $num) { status { name } } }
    }' --jq '.data.repository.issue.status.name | tojson' 2>/dev/null
}

ST_FROM=null
ST_FROM_OK=0
if [[ "$DRY" -eq 0 ]]; then
  ST_FROM="$(status_now)" && ST_FROM_OK=1 || ST_FROM=null
  [[ -n "$ST_FROM" ]] || ST_FROM=null
fi

# A note that posted before a failed close has still changed the task, so what
# landed is reported rather than left for the user to find.
APPLIED=""
record() {
  [[ -n "$APPLIED" ]] && APPLIED="$APPLIED,"
  APPLIED="$APPLIED$1"
}
report_partial() {
  # APPLIED doubles as the planned list under --dry-run, where nothing has been
  # sent.
  [[ "$DRY" -eq 0 ]] || return 0
  [[ -n "$APPLIED" ]] || return 0
  echo "Stopped part way. What was already applied to #$ISSUE:" >&2
  printf '      %s\n' "$APPLIED" >&2
}
MUT_OUT=""
mutate() {
  local status=0
  MUT_OUT="$(gh_tasks_api "$@")" || status=$?
  if [[ "$status" -ne 0 ]]; then
    report_partial
    exit "$status"
  fi
}

# The note goes first: a close is what a reader sees in the timeline, and a
# reason posted after it reads as a remark about an already-settled task.
if [[ -n "$NOTE" ]]; then
  if [[ "$DRY" -eq 1 ]]; then
    record "{\"comment\": $(gh_tasks_json_string "$NOTE")}"
  else
    mutate -f sub="$ISSUE_ID" -f body="$NOTE" \
      -f query='mutation($sub: ID!, $body: String!) {
        addComment(input: {subjectId: $sub, body: $body}) {
          commentEdge { node { url } }
        }
      }' --jq '.data.addComment.commentEdge.node.url | tojson'
    record "{\"comment\": $MUT_OUT}"
  fi
fi

NEW_REASON=""
if [[ "$DRY" -eq 1 ]]; then
  record "{\"closed\": \"$STATE_REASON\"}"
else
  DUP_ARGS=()
  [[ -n "$DUP_ID" ]] && DUP_ARGS=(-f dup="$DUP_ID")
  mutate -f id="$ISSUE_ID" -f reason="$STATE_REASON" \
    ${DUP_ARGS[@]+"${DUP_ARGS[@]}"} \
    -f query='mutation($id: ID!, $reason: IssueClosedStateReason!, $dup: ID = null) {
      closeIssue(input: {issueId: $id, stateReason: $reason, duplicateIssueId: $dup}) {
        issue { state stateReason }
      }
    }' --jq '"\(.data.closeIssue.issue.state)\t\(.data.closeIssue.issue.stateReason)"'
  NEW_REASON="$(printf '%s' "$MUT_OUT" | awk -F'\t' '{ print $2; exit }')"
  STATE="$(printf '%s' "$MUT_OUT" | awk -F'\t' '{ print $1; exit }')"
  record "{\"closed\": \"${NEW_REASON:-$STATE_REASON}\"}"
  # GitHub answers with the reason it stored, so a reason that did not take is
  # visible here rather than only on the board days later.
  [[ -z "$NEW_REASON" || "$NEW_REASON" == "$STATE_REASON" ]] \
    || add_warning "asked to close as $STATE_REASON but GitHub recorded $NEW_REASON"
  if ST_TO="$(status_now)"; then
    [[ -n "$ST_TO" ]] || ST_TO=null
    record "{\"issueStatus\": {\"from\": $ST_FROM, \"to\": $ST_TO}}"
    [[ "$ST_FROM_OK" -eq 1 ]] \
      || add_warning "could not read #$ISSUE's issue status before the close, so its \"from\" is null"
  else
    add_warning "could not read #$ISSUE's issue status after the close, so it is not reported"
  fi
fi

printf '{\n'
printf '  "action": "close",\n'
printf '  "dryRun": %s,\n' "$([[ "$DRY" -eq 1 ]] && echo true || echo false)"
printf '  "board": {"owner": "%s", "number": %s, "title": %s, "url": %s},\n' \
  "$LOGIN" "$NUMBER" "${B_TITLE:-null}" "${B_URL:-null}"
printf '  "discovery": {"source": "%s", "declaredVisibility": "%s"},\n' "$SOURCE" "$DECLARED"
printf '  "repo": "%s",\n' "$REPO"
printf '  "visibility": "%s",\n' "$VIS"
printf '  "issue": %s,\n' "$ISSUE"
printf '  "title": %s,\n' "${I_TITLE:-null}"
printf '  "state": "%s",\n' "$STATE"
printf '  "url": %s,\n' "${I_URL:-null}"
ON_BOARD=false
[[ -n "$ITEM_ID" ]] && ON_BOARD=true
[[ -z "$ITEM_ID" && "$ITEMS_CUT" -eq 1 ]] && ON_BOARD=null
printf '  "onBoard": %s,\n' "$ON_BOARD"
printf '  "reason": "%s",\n' "$STATE_REASON"
printf '  "duplicateOf": %s,\n' "${DUP:-null}"
printf '  "%s": [%s],\n' "$([[ "$DRY" -eq 1 ]] && echo planned || echo applied)" "$APPLIED"
printf '  "warnings": [%s]\n' "$WARNINGS"
printf '}\n'
