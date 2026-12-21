#!/usr/bin/env bash
# Changes one task: its board fields, its title, milestone and status, a note
# appended as a comment, its parent.
# Usage: gh_tasks_update.sh <issue_number> [--field "Name=Value"]...
#                           [--clear "Name"]... [--title "..."]
#                           [--milestone "name"|none] [--status "name"]
#                           [--note "text"] [--parent N]
#                           [--repo owner/name] [--owner login --number N]
#                           [--dry-run] [--public-ok]
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: gh_tasks_update.sh <issue_number> [options]

Changes one task and prints what it changed as JSON. Field values, the title,
the milestone, the issue's status and the parent are set; a note is appended as
a comment, never replacing the body.

Options:
  --field "Name=Value"   set a board field, repeatable
  --clear "Name"         unset a board field, repeatable
  --title "..."          rename the issue; give --note too, saying why
  --milestone "name"     set the issue's milestone, matched exactly and then
                         ignoring case; "none" clears it
  --status "name"        set the issue's own status, one that keeps it open,
                         matched exactly and then ignoring case. A board's
                         Status field is separate: set it with --field
  --note "text"          append a comment
  --parent N             make issue N this task's parent
  --repo owner/name      the repository holding the task (default: the current
                         one), which is also the repository the board is found
                         for
  --owner login          board owner, skipping discovery
  --number N             board number, skipping discovery
  --dry-run              resolve and print what would be sent, writing nothing
  --public-ok            permit a write that would be world-readable: anything
                         written to an issue in a PUBLIC repository, or a field
                         on a PUBLIC board
  -h, --help             this text

Field and value names are matched against the board's own field list, exactly
first and then ignoring case, and a name matching more than one field is
refused rather than guessed. Nothing is written for a name the board does not
have.

A field the board derives from the issue is not stored on the board, so
--field refuses it. The title and milestone have flags of their own; labels and
assignees are not written yet, and neither are multi-select fields.

Every field name and value, the milestone, and that the parent exists are
checked before anything is written. GitHub can still refuse a write no check
foresees, such as a parent that would make a loop, and the output then names
what had already been applied. The writes go in this order: status, board
fields, parent, title, milestone, and the note last, so a note explaining a
change posts only once the change has landed.

--status refuses a status that closes the issue, such as Done, and names the
gh_tasks_close.sh reason that closes it with that status instead, since a close
posts its note first. A closed issue is refused too: reopening is not
implemented. Issue statuses are a GitHub preview feature, read only when
--status is given.

A change to board fields alone needs --public-ok only when the board is
public. A field value lives on the board, so a private board keeps it private
even when the issue's repository is public. The exception is Status on an open
issue, when the board's Auto-close workflow is on or the script cannot tell
whether it is: that change can close the issue, so it follows the repository's
rule. The output says so, in a warning or ahead of a refusal, and says when the
board closed the issue within the few seconds the script waits.

The body is never rewritten. A task's body says what is true now and its
comments are its history, so a correction is a comment.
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
# An interrupt reports what was written and what was being sent, as a failed
# write does.
trap 'declare -F report_partial >/dev/null && report_partial; gh_tasks_cleanup; exit 130' INT
trap 'declare -F report_partial >/dev/null && report_partial; gh_tasks_cleanup; exit 143' TERM

ISSUE=""
REPO=""
LOGIN=""
NUMBER=""
NOTE=""
PARENT=""
TITLE_NEW=""
HAVE_TITLE=0
MS_WANT=""
HAVE_MS=0
STATUS_WANT=""
HAVE_STATUS=0
DRY=0
PUBLIC_OK=0
SETS=()
CLEARS=()

# Read by gh_tasks_need_value: a flag written where a value belongs is refused
# rather than consumed as that value.
GH_TASKS_FLAGS="--field --clear --title --milestone --status --note --parent --repo --owner --number --dry-run --public-ok"

while [[ $# -gt 0 ]]; do
  case "$1" in
    (--field)     gh_tasks_need_value --field $# "${2:-}" "$GH_TASKS_FLAGS"; SETS+=("$2"); shift 2 ;;
    (--clear)     gh_tasks_need_value --clear $# "${2:-}" "$GH_TASKS_FLAGS"; CLEARS+=("$2"); shift 2 ;;
    (--title)     gh_tasks_need_value --title $# "${2:-}" "$GH_TASKS_FLAGS"; TITLE_NEW="$2"; HAVE_TITLE=1; shift 2 ;;
    (--milestone) gh_tasks_need_value --milestone $# "${2:-}" "$GH_TASKS_FLAGS"; MS_WANT="$2"; HAVE_MS=1; shift 2 ;;
    (--status)    gh_tasks_need_value --status $# "${2:-}" "$GH_TASKS_FLAGS"; STATUS_WANT="$2"; HAVE_STATUS=1; shift 2 ;;
    (--note)      gh_tasks_need_value --note $# "${2:-}" "$GH_TASKS_FLAGS"; NOTE="$2"; shift 2 ;;
    (--parent)    gh_tasks_need_value --parent $# "${2:-}" "$GH_TASKS_FLAGS"; PARENT="$2"; shift 2 ;;
    (--repo)      gh_tasks_need_value --repo $# "${2:-}" "$GH_TASKS_FLAGS"; REPO="$2"; shift 2 ;;
    (--owner)     gh_tasks_need_value --owner $# "${2:-}" "$GH_TASKS_FLAGS"; LOGIN="$2"; shift 2 ;;
    (--number)    gh_tasks_need_value --number $# "${2:-}" "$GH_TASKS_FLAGS"; NUMBER="$2"; shift 2 ;;
    (--dry-run)   DRY=1; shift ;;
    (--public-ok) PUBLIC_OK=1; shift ;;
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
if [[ -n "$PARENT" ]] && ! [[ "$PARENT" =~ ^[1-9][0-9]*$ ]]; then
  echo "Error: --parent must be an issue number with no leading zeros, got: $PARENT" >&2
  exit 1
fi
if [[ -n "$PARENT" && "$PARENT" == "$ISSUE" ]]; then
  echo "Error: a task cannot be its own parent." >&2
  exit 1
fi
if { [[ -n "$LOGIN" ]] && [[ -z "$NUMBER" ]]; } || { [[ -z "$LOGIN" ]] && [[ -n "$NUMBER" ]]; }; then
  echo "Error: --owner and --number go together." >&2
  exit 1
fi
if [[ ${#SETS[@]} -eq 0 && ${#CLEARS[@]} -eq 0 && -z "$NOTE" && -z "$PARENT" \
      && "$HAVE_TITLE" -eq 0 && "$HAVE_MS" -eq 0 && "$HAVE_STATUS" -eq 0 ]]; then
  echo "Error: nothing to change. Give --field, --clear, --title, --milestone, --status, --note or --parent." >&2
  exit 1
fi
if [[ "$HAVE_TITLE" -eq 1 ]]; then
  if [[ -z "${TITLE_NEW//[[:space:]]/}" ]]; then
    echo "Error: --title cannot be empty." >&2
    exit 1
  fi
  if [[ "$TITLE_NEW" == *$'\n'* || "$TITLE_NEW" == *$'\r'* ]]; then
    echo "Error: --title must be one line." >&2
    exit 1
  fi
  if [[ ${#TITLE_NEW} -gt 256 ]]; then
    echo "Error: --title is ${#TITLE_NEW} characters; GitHub allows 256." >&2
    exit 1
  fi
fi
MS_CLEAR=0
if [[ "$HAVE_MS" -eq 1 ]]; then
  if [[ -z "${MS_WANT//[[:space:]]/}" ]]; then
    echo "Error: --milestone needs a name, or none to clear it." >&2
    exit 1
  fi
  [[ "$(printf '%s' "$MS_WANT" | tr '[:upper:]' '[:lower:]')" == none ]] && MS_CLEAR=1
fi
if [[ "$HAVE_STATUS" -eq 1 && -z "${STATUS_WANT//[[:space:]]/}" ]]; then
  echo "Error: --status needs a name." >&2
  exit 1
fi
for spec in ${SETS[@]+"${SETS[@]}"}; do
  case "$spec" in
    (*=*) ;;
    (*) echo "Error: --field takes Name=Value, got: $spec" >&2; exit 1 ;;
  esac
done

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

PROJECT_ID="$(gh_tasks_resolved "$RESOLVED" PROJECT)"
[[ -n "$PROJECT_ID" ]] || { echo "Error: no board $NUMBER under $LOGIN, or no access to it." >&2; exit 1; }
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
FIELDS_TOTAL="$(gh_tasks_resolved "$RESOLVED" FIELDSTOTAL)"
B_PUBLIC="$(gh_tasks_resolved "$RESOLVED" BOARDPUBLIC)"
FIELD_PAGE="$(gh_tasks_field_page)" || exit $?

FIELD_WRITE=0
[[ ${#SETS[@]} -gt 0 || ${#CLEARS[@]} -gt 0 ]] && FIELD_WRITE=1

if [[ -z "$ITEM_ID" ]] && { [[ ${#SETS[@]} -gt 0 ]] || [[ ${#CLEARS[@]} -gt 0 ]]; }; then
  echo "Error: issue #$ISSUE is not on board $NUMBER under $LOGIN, so it has no" >&2
  echo "  field values to set. Add it to the board first." >&2
  exit 1
fi

# Every field and value is resolved here, so a misspelled one refuses while
# nothing has changed. The write loops below only send what this settled.
STATUS_SET=0
SET_FID=()
SET_KIND=()
SET_CANON=()
SET_VID=()
SET_SHOWN=()
SET_STATUS=()
for spec in ${SETS[@]+"${SETS[@]}"}; do
  FOUND="$(gh_tasks_field_id "$RESOLVED" "${spec%%=*}")" || exit $?
  IFS=$'\t' read -r FID KIND CANON <<<"$FOUND"
  gh_tasks_field_writable "$CANON" "$KIND"
  gh_tasks_field_value "$RESOLVED" "$FID" "$KIND" "$CANON" "${spec#*=}" \
    "$REPO" "$LOGIN" "$NUMBER" "$SOURCE"
  IS_STATUS=0
  # GitHub will not rename a board's built-in Status field, and no other field
  # may take the name in any case, so the name finds the field Auto-close watches.
  if [[ "$(printf '%s' "$CANON" | tr '[:upper:]' '[:lower:]')" == status ]]; then
    IS_STATUS=1
    STATUS_SET=1
  fi
  SET_FID+=("$FID")
  SET_KIND+=("$KIND")
  SET_CANON+=("$CANON")
  SET_VID+=("$GH_TASKS_VALUE_ID")
  SET_SHOWN+=("$GH_TASKS_VALUE_SHOWN")
  SET_STATUS+=("$IS_STATUS")
done
CLR_FID=()
CLR_CANON=()
for name in ${CLEARS[@]+"${CLEARS[@]}"}; do
  FOUND="$(gh_tasks_field_id "$RESOLVED" "$name")" || exit $?
  IFS=$'\t' read -r FID KIND CANON <<<"$FOUND"
  gh_tasks_field_writable "$CANON" "$KIND"
  CLR_FID+=("$FID")
  CLR_CANON+=("$CANON")
done

AUTOCLOSE=false
[[ "$STATUS_SET" -eq 1 && "$STATE" == OPEN ]] && AUTOCLOSE="$(gh_tasks_board_autocloses "$LOGIN" "$NUMBER")"

WARNINGS=""
add_warning() {
  [[ -n "$WARNINGS" ]] && WARNINGS="$WARNINGS,"
  WARNINGS="$WARNINGS$(gh_tasks_json_string "$1")"
}

if [[ "$STATE" == "CLOSED" && "$DRY" -eq 1 ]]; then
  add_warning "issue #$ISSUE is closed; the change would be applied to a closed task"
elif [[ "$STATE" == "CLOSED" ]]; then
  add_warning "issue #$ISSUE is closed; the change was applied to a closed task"
fi
if [[ "$STATUS_SET" -eq 1 && "$STATE" == OPEN ]]; then
  case "$AUTOCLOSE" in
    (true)       add_warning "board $NUMBER closes an issue when its Status reaches the done value (GitHub's Auto-close workflow), so this change can close #$ISSUE" ;;
    (unknown)    add_warning "board $NUMBER's workflow list does not show whether its Auto-close workflow is on, so this Status change was treated as one that can close #$ISSUE" ;;
    (unreadable) add_warning "could not read board $NUMBER's workflows, so this Status change was treated as one that can close #$ISSUE; a retry may settle whether it can" ;;
  esac
fi
[[ "$VIS" == "INTERNAL" ]] && add_warning "$REPO is INTERNAL, so this task is visible to everyone in the enterprise"
[[ "$FIELDS_TOTAL" -gt "$FIELD_PAGE" ]] \
  && add_warning "the board has $FIELDS_TOTAL fields; only the first $FIELD_PAGE were read, so a field beyond them cannot be named (raise GH_TASKS_FIELD_PAGE)"

[[ -z "$ITEM_ID" ]] && add_warning "issue #$ISSUE is not on board $NUMBER under $LOGIN"

# The title and milestone are settled before the guard and the first write. One
# already in place sends nothing, so it is no write to the issue, and a
# misspelled milestone refuses while nothing has changed.
TITLE_SKIP=0
if [[ "$HAVE_TITLE" -eq 1 ]]; then
  if [[ "$(gh_tasks_json_string "$TITLE_NEW")" == "$I_TITLE" ]]; then
    TITLE_SKIP=1
    add_warning "issue #$ISSUE already has that title; nothing was sent for it"
  elif [[ -z "$NOTE" ]]; then
    add_warning "retitled with no --note: the issue's timeline keeps the old title, but not why it changed"
  fi
fi

MS_ID=""
MS_TITLE=""
MS_FROM=""
MS_SKIP=0
if [[ "$HAVE_MS" -eq 1 ]]; then
  MSTATUS=0
  MS_LINES="$(gh_tasks_milestone_lookup "$REPO" "$ISSUE" "$MS_WANT")" || MSTATUS=$?
  [[ "$MSTATUS" -eq 0 ]] || exit "$MSTATUS"
  MS_FROM="$(printf '%s\n' "$MS_LINES" | awk '/^CURRENT\t/ { sub(/^CURRENT\t/, ""); print; exit }')"
  if [[ "$MS_CLEAR" -eq 1 ]]; then
    if printf '%s\n' "$MS_LINES" | awk -F'\t' '
        $1 == "MILESTONE" { t = $4; for (i = 5; i <= NF; i++) t = t "\t" $i
                            if (tolower(t) == "none") found = 1 }
        END { exit !found }'; then
      echo "Error: $REPO has a milestone titled none, so --milestone none could mean" >&2
      echo "  clearing the milestone or setting that one. Nothing was written." >&2
      exit 1
    fi
    if [[ -z "$MS_FROM" ]]; then
      MS_SKIP=1
      add_warning "issue #$ISSUE has no milestone, so there was nothing to clear"
    fi
  else
    PICK_STATUS=0
    PICKED="$(gh_tasks_milestone_pick "$MS_LINES" "$MS_WANT" "$REPO")" || PICK_STATUS=$?
    if [[ "$PICK_STATUS" -eq 2 ]]; then
      OPEN_MS="$(gh_tasks_api -f owner="${REPO%%/*}" -f name="${REPO#*/}" \
        -f query='query($owner: String!, $name: String!) {
          repository(owner: $owner, name: $name) {
            milestones(first: 20, states: [OPEN]) { totalCount nodes { title } }
          }
        }' --jq '.data.repository.milestones | "\(.totalCount)", (.nodes[] | "    \(.title | gsub("[\r\n]"; "\ufffd"))")')" || OPEN_MS=""
      if [[ -n "$OPEN_MS" ]]; then
        if [[ "${OPEN_MS%%$'\n'*}" == 0 ]]; then
          echo "  It has no open milestones. Creating one is not implemented." >&2
        else
          echo "  Its open milestones (${OPEN_MS%%$'\n'*} in all):" >&2
          printf '%s\n' "${OPEN_MS#*$'\n'}" >&2
        fi
      fi
      exit 1
    fi
    [[ "$PICK_STATUS" -eq 0 ]] || exit 1
    IFS=$'\t' read -r MS_ID MS_STATE MS_TITLE <<<"$PICKED"
    [[ "$MS_STATE" == CLOSED ]] && add_warning "milestone '$MS_TITLE' is closed"
    if [[ "$MS_FROM" == "$MS_TITLE" ]]; then
      MS_SKIP=1
      add_warning "issue #$ISSUE is already in milestone '$MS_TITLE'; nothing was sent for it"
    fi
  fi
fi

# The status is settled here too, so a name the repository does not have, or
# one that would close the issue, refuses while nothing has changed.
ST_ID=""
ST_NAME=""
ST_FROM=""
ST_SKIP=0
if [[ "$HAVE_STATUS" -eq 1 ]]; then
  if [[ "$STATE" == OPEN ]]; then
    SSTATUS=0
    ST_LINES="$(gh_tasks_status_lookup "$REPO" "$ISSUE")" || SSTATUS=$?
    if [[ "$SSTATUS" -ne 0 ]]; then
      if [[ "$SSTATUS" -ne 77 ]]; then
        echo "  Reading $REPO's issue statuses failed, so nothing was written. A retry may work." >&2
        echo "  If the error above names a field or type that does not exist, GitHub has" >&2
        echo "  changed issue statuses, which are a preview feature." >&2
      fi
      exit "$SSTATUS"
    fi
    # Read again with the statuses, since the issue may have closed meanwhile.
    [[ "$(gh_tasks_resolved "$ST_LINES" ISSUESTATE)" == CLOSED ]] && STATE=CLOSED
  fi
  if [[ "$STATE" != OPEN ]]; then
    echo "Error: #$ISSUE is closed. Its status is set here only while it is open, and" >&2
    echo "  reopening is not implemented. Nothing was written." >&2
    exit 1
  fi
  PICKED="$(gh_tasks_status_pick "$ST_LINES" "$STATUS_WANT" "$REPO")" || exit 1
  IFS=$'\t' read -r ST_ID ST_STATE ST_REASON ST_NAME <<<"$PICKED"
  if [[ "$ST_STATE" == CLOSED ]]; then
    echo "Error: the status '$ST_NAME' closes the issue, so setting it is a close. Nothing" >&2
    echo "  was written. gh_tasks_close.sh closes it with the note posted first, and GitHub" >&2
    case "$ST_REASON" in
      (COMPLETED)   echo "  gives it the matching status: run it with --reason completed." >&2 ;;
      (NOT_PLANNED) echo "  gives it the matching status: run it with --reason not-planned." >&2 ;;
      (DUPLICATE)   echo "  gives it the matching status: run it with --duplicate-of N." >&2 ;;
      (*)           echo "  gives it the status matching the --reason that fits: completed (the default)," >&2
                    echo "  not-planned or duplicate." >&2 ;;
    esac
    exit 1
  fi
  if [[ "$ST_STATE" != OPEN ]]; then
    echo "Error: GitHub did not say whether the status '$ST_NAME' closes the issue, so it" >&2
    echo "  was not set. Nothing was written." >&2
    exit 1
  fi
  ST_FROM="$(gh_tasks_resolved "$ST_LINES" CURRENT)"
  if [[ "$(gh_tasks_resolved "$ST_LINES" CURRENTID)" == "$ST_ID" ]]; then
    ST_SKIP=1
    add_warning "issue #$ISSUE already has the status '$ST_NAME'; nothing was sent for it"
  elif [[ "$(gh_tasks_resolved "$ST_LINES" CANSET)" != true ]]; then
    echo "Error: GitHub says this account cannot set #$ISSUE's status. Nothing was written." >&2
    exit 1
  fi
fi

DIRECT=0
[[ -n "$NOTE" || -n "$PARENT" ]] && DIRECT=1
[[ "$HAVE_TITLE" -eq 1 && "$TITLE_SKIP" -eq 0 ]] && DIRECT=1
[[ "$HAVE_MS" -eq 1 && "$MS_SKIP" -eq 0 ]] && DIRECT=1
[[ "$HAVE_STATUS" -eq 1 && "$ST_SKIP" -eq 0 ]] && DIRECT=1
ISSUE_WRITE="$(gh_tasks_issue_write "$DIRECT" "$STATUS_SET" "$AUTOCLOSE" "$STATE")"
# Said ahead of a refusal as well as in the warnings, so a dry run that refuses
# still says the change can close the issue.
CLOSE_LINE=""
case "$AUTOCLOSE" in
  (true)       CLOSE_LINE="Setting Status can close #$ISSUE: board $NUMBER's Auto-close workflow is on, and closes the issue when Status reaches the done value." ;;
  (unknown)    CLOSE_LINE="Setting Status can close #$ISSUE: board $NUMBER's workflow list does not show whether Auto-close is on, and when it is, it closes the issue when Status reaches the done value." ;;
  (unreadable) CLOSE_LINE="Setting Status can close #$ISSUE: board $NUMBER's workflows could not be read, so whether Auto-close is on is unknown; a retry may settle it." ;;
esac
gh_tasks_write_guard "$DECLARED" "$VIS" "$REPO" "$B_PUBLIC" \
  "$ISSUE_WRITE" "$FIELD_WRITE" "$PUBLIC_OK" "board $NUMBER under $LOGIN" "$CLOSE_LINE"

# The parent is looked up before the first write, so a missing one refuses
# while nothing has changed.
PARENT_ID=""
if [[ -n "$PARENT" ]]; then
  PSTATUS=0
  PARENT_ID="$(gh_tasks_api -f owner="${REPO%%/*}" -f name="${REPO#*/}" -F num="$PARENT" \
    -f query='query($owner: String!, $name: String!, $num: Int!) {
      repository(owner: $owner, name: $name) { issue(number: $num) { id } }
    }' --jq '.data.repository.issue.id // ""')" || PSTATUS=$?
  # gh has already named the number it could not resolve; this says which
  # lookup wanted it.
  if [[ "$PSTATUS" -eq 44 ]]; then
    echo "  $REPO has no issue #$PARENT to make the parent." >&2
    exit 44
  fi
  if [[ "$PSTATUS" -ne 0 ]]; then
    exit "$PSTATUS"
  fi
  if [[ -z "$PARENT_ID" ]]; then
    echo "Error: $REPO has no issue #$PARENT to make the parent." >&2
    exit 44
  fi
fi

# A write that stops half way has still changed the queue, so what landed is
# reported before the failure rather than left for the user to discover.
APPLIED=""
STATUS_SENT=0
# What is being sent and has not yet been confirmed. An interrupt or a failed
# call can leave it landed with no answer, so it is reported as possibly done.
PENDING=""
PENDING_STATUS=0
record() {
  [[ -n "$APPLIED" ]] && APPLIED="$APPLIED,"
  APPLIED="$APPLIED$1"
  PENDING=""
  PENDING_STATUS=0
}
report_partial() {
  # APPLIED doubles as the planned list under --dry-run, where nothing has been
  # sent.
  [[ "$DRY" -eq 0 ]] || return 0
  [[ -n "$APPLIED" || -n "$PENDING" ]] || return 0
  echo "Stopped part way. What was already applied to #$ISSUE:" >&2
  if [[ -n "$APPLIED" ]]; then
    printf '      %s\n' "$APPLIED" >&2
  else
    echo "      nothing confirmed" >&2
  fi
  if [[ -n "$PENDING" ]]; then
    echo "  This was being sent when it stopped, and may or may not have landed:" >&2
    printf '      %s\n' "$PENDING" >&2
  fi
  if [[ "$AUTOCLOSE" != false && "$STATUS_SENT" -eq 1 ]]; then
    echo "  The board's Status field was set, so board $NUMBER's Auto-close workflow may still close #$ISSUE." >&2
  elif [[ "$AUTOCLOSE" != false && "$PENDING_STATUS" -eq 1 ]]; then
    echo "  The board's Status field may have been set, so board $NUMBER's Auto-close workflow may close #$ISSUE." >&2
  fi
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

mutate_field() {
  local fid="$1" kind="$2" name="$3" value="$4" status=0
  MUT_OUT="$(gh_tasks_field_write "$PROJECT_ID" "$ITEM_ID" "$fid" "$kind" "$value")" || status=$?
  if [[ "$status" -ne 0 ]]; then
    report_partial
    exit "$status"
  fi
  [[ -n "$MUT_OUT" ]] || { echo "Error: setting '$name' returned no item." >&2; report_partial; exit 1; }
}

# The status goes ahead of the board fields: a board Status write can make the
# board's Auto-close workflow close the issue, and the status is only to be set
# on an open one.
if [[ "$HAVE_STATUS" -eq 1 && "$ST_SKIP" -eq 0 ]]; then
  ST_FROM_JSON=null
  [[ -n "$ST_FROM" ]] && ST_FROM_JSON="$(gh_tasks_json_string "$ST_FROM")"
  ST_TO="$ST_NAME"
  if [[ "$DRY" -eq 0 ]]; then
    PENDING="{\"issueStatus\": {\"from\": $ST_FROM_JSON, \"to\": $(gh_tasks_json_string "$ST_NAME")}}"
    mutate -f i="$ISSUE_ID" -f s="$ST_ID" \
      -f query='mutation($i: ID!, $s: ID!) {
        setIssueStatus(input: {issueId: $i, statusId: $s}) { issue { status { id name } } }
      }' --jq '.data.setIssueStatus.issue.status | "\(.id // "")\t\(.name // "" | gsub("[\r\n]"; "\ufffd"))"'
    # Reported as GitHub stored it, rather than as it was sent.
    ST_TO="${MUT_OUT#*$'\t'}"
    if [[ -z "${MUT_OUT%%$'\t'*}" ]]; then
      echo "Error: setting #$ISSUE's status returned none." >&2
      report_partial
      exit 1
    fi
    if [[ "${MUT_OUT%%$'\t'*}" != "$ST_ID" ]]; then
      echo "Error: asked for the status '$ST_NAME', but GitHub answered that #$ISSUE has '$ST_TO'." >&2
      report_partial
      exit 1
    fi
  fi
  record "{\"issueStatus\": {\"from\": $ST_FROM_JSON, \"to\": $(gh_tasks_json_string "$ST_TO")}}"
fi

i=0
while [[ "$i" -lt ${#SET_FID[@]} ]]; do
  ENTRY="{\"field\": $(gh_tasks_json_string "${SET_CANON[$i]}"), \"value\": $(gh_tasks_json_string "${SET_SHOWN[$i]}")}"
  if [[ "$DRY" -eq 0 ]]; then
    PENDING="$ENTRY"
    PENDING_STATUS="${SET_STATUS[$i]}"
    mutate_field "${SET_FID[$i]}" "${SET_KIND[$i]}" "${SET_CANON[$i]}" "${SET_VID[$i]}"
    if [[ "${SET_STATUS[$i]}" -eq 1 ]]; then STATUS_SENT=1; fi
  fi
  record "$ENTRY"
  i=$((i + 1))
done

i=0
while [[ "$i" -lt ${#CLR_FID[@]} ]]; do
  ENTRY="{\"field\": $(gh_tasks_json_string "${CLR_CANON[$i]}"), \"value\": null}"
  if [[ "$DRY" -eq 0 ]]; then
    PENDING="$ENTRY"
    mutate -f p="$PROJECT_ID" -f i="$ITEM_ID" -f f="${CLR_FID[$i]}" \
      -f query='mutation($p: ID!, $i: ID!, $f: ID!) {
        clearProjectV2ItemFieldValue(input: {projectId: $p, itemId: $i, fieldId: $f}) {
          projectV2Item { id }
        }
      }' --jq '.data.clearProjectV2ItemFieldValue.projectV2Item.id'
  fi
  record "$ENTRY"
  i=$((i + 1))
done

if [[ -n "$PARENT" ]]; then
  if [[ "$DRY" -eq 1 ]]; then
    record "{\"parent\": $PARENT}"
  else
    # replaceParent: an issue has one parent, and a task being given a new one
    # is being moved rather than gaining a second.
    PENDING="{\"parent\": $PARENT}"
    mutate -f parent="$PARENT_ID" -f sub="$ISSUE_ID" \
      -f query='mutation($parent: ID!, $sub: ID!) {
        addSubIssue(input: {issueId: $parent, subIssueId: $sub, replaceParent: true}) {
          issue { number }
        }
      }' --jq '.data.addSubIssue.issue.number // ""'
    record "{\"parent\": $PARENT}"
  fi
fi

if [[ "$HAVE_TITLE" -eq 1 && "$TITLE_SKIP" -eq 0 ]]; then
  TITLE_TO="$TITLE_NEW"
  if [[ "$DRY" -eq 0 ]]; then
    PENDING="{\"title\": {\"from\": ${I_TITLE:-null}, \"to\": $(gh_tasks_json_string "$TITLE_NEW")}}"
    mutate -f i="$ISSUE_ID" -f t="$TITLE_NEW" \
      -f query='mutation($i: ID!, $t: String!) {
        updateIssue(input: {id: $i, title: $t}) { issue { title } }
      }' --jq '.data.updateIssue.issue.title // ""'
    [[ -n "$MUT_OUT" ]] || { echo "Error: renaming #$ISSUE returned no title." >&2; report_partial; exit 1; }
    # Reported as GitHub stored it, rather than as it was sent.
    TITLE_TO="$MUT_OUT"
  fi
  record "{\"title\": {\"from\": ${I_TITLE:-null}, \"to\": $(gh_tasks_json_string "$TITLE_TO")}}"
  [[ "$DRY" -eq 1 ]] || I_TITLE="$(gh_tasks_json_string "$TITLE_TO")"
fi

if [[ "$HAVE_MS" -eq 1 && "$MS_SKIP" -eq 0 ]]; then
  MS_FROM_JSON=null
  [[ -n "$MS_FROM" ]] && MS_FROM_JSON="$(gh_tasks_json_string "$MS_FROM")"
  MS_TO_JSON=null
  [[ "$MS_CLEAR" -eq 1 ]] || MS_TO_JSON="$(gh_tasks_json_string "$MS_TITLE")"
  ENTRY="{\"milestone\": {\"from\": $MS_FROM_JSON, \"to\": $MS_TO_JSON}}"
  [[ "$DRY" -eq 1 ]] || PENDING="$ENTRY"
  if [[ "$DRY" -eq 0 && "$MS_CLEAR" -eq 1 ]]; then
    mutate -f i="$ISSUE_ID" \
      -f query='mutation($i: ID!) {
        updateIssue(input: {id: $i, milestoneId: null}) { issue { number milestone { title } } }
      }' --jq '.data.updateIssue.issue | select(.milestone == null) | .number'
    [[ -n "$MUT_OUT" ]] || { echo "Error: clearing #$ISSUE's milestone did not take." >&2; report_partial; exit 1; }
  elif [[ "$DRY" -eq 0 ]]; then
    mutate -f i="$ISSUE_ID" -f m="$MS_ID" \
      -f query='mutation($i: ID!, $m: ID!) {
        updateIssue(input: {id: $i, milestoneId: $m}) { issue { milestone { title } } }
      }' --jq '.data.updateIssue.issue.milestone.title // ""'
    [[ -n "$MUT_OUT" ]] || { echo "Error: setting #$ISSUE's milestone returned none." >&2; report_partial; exit 1; }
  fi
  record "$ENTRY"
fi

if [[ -n "$NOTE" ]]; then
  if [[ "$DRY" -eq 1 ]]; then
    record "{\"comment\": $(gh_tasks_json_string "$NOTE")}"
  else
    PENDING="{\"comment\": $(gh_tasks_json_string "$NOTE")}"
    mutate -f sub="$ISSUE_ID" -f body="$NOTE" \
      -f query='mutation($sub: ID!, $body: String!) {
        addComment(input: {subjectId: $sub, body: $body}) {
          commentEdge { node { url } }
        }
      }' --jq '.data.addComment.commentEdge.node.url | tojson'
    record "{\"comment\": $MUT_OUT}"
  fi
fi

# The Auto-close workflow closes the issue about a second after the Status
# write, and nothing in the mutation's answer says so. The state is read again a
# few times, and only after a Status change on a board that may close.
if [[ "$DRY" -eq 0 && "$STATUS_SET" -eq 1 && "$AUTOCLOSE" != false && "$STATE" == OPEN ]]; then
  NOW=""
  for _ in 1 2 3 4 5; do
    sleep 1
    NOW="$(gh_tasks_api -f owner="${REPO%%/*}" -f name="${REPO#*/}" -F num="$ISSUE" \
      -f query='query($owner: String!, $name: String!, $num: Int!) {
        repository(owner: $owner, name: $name) { issue(number: $num) { state } }
      }' --jq '.data.repository.issue.state // ""' 2>/dev/null)" || NOW=""
    [[ "$NOW" == CLOSED ]] && break
  done
  if [[ "$NOW" == CLOSED ]]; then
    STATE=CLOSED
    if [[ -n "$NOTE" ]]; then
      add_warning "#$ISSUE is now CLOSED, most likely by board $NUMBER's Auto-close workflow answering the Status change"
    else
      add_warning "#$ISSUE is now CLOSED, most likely by board $NUMBER's Auto-close workflow answering the Status change; no note says why"
    fi
    [[ "$HAVE_STATUS" -eq 1 ]] \
      && add_warning "#$ISSUE had the status '$ST_NAME' before it closed, and closing may have replaced it"
  elif [[ -z "$NOW" ]]; then
    add_warning "could not read #$ISSUE's state after the change, so whether the board closed it is unknown"
  fi
fi

printf '{\n'
printf '  "action": "update",\n'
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
printf '  "onBoard": %s,\n' "$([[ -n "$ITEM_ID" ]] && echo true || echo false)"
printf '  "%s": [%s],\n' "$([[ "$DRY" -eq 1 ]] && echo planned || echo applied)" "$APPLIED"
printf '  "warnings": [%s]\n' "$WARNINGS"
printf '}\n'
