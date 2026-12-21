#!/usr/bin/env bash
# Creates a task: an issue in the destination repository, on the board, with its
# board fields set.
# Usage: gh_tasks_add.sh --title "..." [--body "..."] [--field "Name=Value"]...
#                        [--label name]... [--parent N] [--repo owner/name]
#                        [--owner login --number N] [--dry-run] [--public-ok]
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: gh_tasks_add.sh --title "..." [options]

Creates one task and prints it as JSON: an issue in the destination repository,
placed on the board, with its board fields set.

Options:
  --title "..."          the task's one-line claim (required)
  --body "..."           the working note
  --field "Name=Value"   set a board field, repeatable
  --label name           add a repository label, repeatable
  --parent N             make issue N this task's parent
  --repo owner/name      where the issue is created (default: the current
                         repository), which is also the repository the board is
                         found for
  --owner login          board owner, skipping discovery
  --number N             board number, skipping discovery
  --dry-run              resolve and print what would be sent, writing nothing
  --public-ok            permit writing to a PUBLIC repository or board
  -h, --help             this text

Every field name, field value and label is resolved against the board and the
repository BEFORE the issue is created, so a misspelled one refuses while there
is still nothing to clean up.

The issue is created on the board in one call, so there is no window in which it
exists off the board. Its board fields are set afterwards, and a failure there
reports the task that was already created.

New tasks land at the end of the board's order.

A PUBLIC repository needs --public-ok, since the issue is as public as its
repository. A PUBLIC board needs it when the add writes a field there: one
given with --field, or the Status the board's "Item added to project" workflow
sets when it is on, or when the script cannot tell. Placing the task on a
public board with no field written needs nothing.

Only the board named is checked. Another board's Auto-add workflow can also
pull the new task in, by a repository filter or because it holds the parent,
and that board's Item added to project workflow can set a Status there, which
this cannot see.

Setting Status on a board whose Auto-close workflow is on can close the new
task as soon as it is set. That is warned about, and the script then waits up
to five seconds and reports the task's state, which is null when it could not
be read.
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
# report_partial exists from just before the create is sent, so an interrupt
# after that point says what it may have left behind.
trap 'declare -F report_partial >/dev/null && report_partial; gh_tasks_cleanup; exit 130' INT
trap 'declare -F report_partial >/dev/null && report_partial; gh_tasks_cleanup; exit 143' TERM

TITLE=""
BODY=""
REPO=""
LOGIN=""
NUMBER=""
PARENT=""
DRY=0
PUBLIC_OK=0
SETS=()
LABELS=()

# Read by gh_tasks_need_value: a flag written where a value belongs is refused
# rather than consumed as that value.
GH_TASKS_FLAGS="--title --body --field --label --parent --repo --owner --number --dry-run --public-ok"

while [[ $# -gt 0 ]]; do
  case "$1" in
    (--title)     gh_tasks_need_value --title $# "${2:-}" "$GH_TASKS_FLAGS"; TITLE="$2"; shift 2 ;;
    (--body)      gh_tasks_need_value --body $# "${2:-}" "$GH_TASKS_FLAGS"; BODY="$2"; shift 2 ;;
    (--field)     gh_tasks_need_value --field $# "${2:-}" "$GH_TASKS_FLAGS"; SETS+=("$2"); shift 2 ;;
    (--label)     gh_tasks_need_value --label $# "${2:-}" "$GH_TASKS_FLAGS"; LABELS+=("$2"); shift 2 ;;
    (--parent)    gh_tasks_need_value --parent $# "${2:-}" "$GH_TASKS_FLAGS"; PARENT="$2"; shift 2 ;;
    (--repo)      gh_tasks_need_value --repo $# "${2:-}" "$GH_TASKS_FLAGS"; REPO="$2"; shift 2 ;;
    (--owner)     gh_tasks_need_value --owner $# "${2:-}" "$GH_TASKS_FLAGS"; LOGIN="$2"; shift 2 ;;
    (--number)    gh_tasks_need_value --number $# "${2:-}" "$GH_TASKS_FLAGS"; NUMBER="$2"; shift 2 ;;
    (--dry-run)   DRY=1; shift ;;
    (--public-ok) PUBLIC_OK=1; shift ;;
    (*) echo "Error: unrecognised argument '$1'" >&2; usage >&2; exit 1 ;;
  esac
done

# A title of spaces is an issue nobody can find again, and GitHub takes it.
if [[ -z "${TITLE//[[:space:]]/}" ]]; then
  echo "Error: --title is required and cannot be blank." >&2
  exit 1
fi
if [[ "${#TITLE}" -gt 256 ]]; then
  echo "Error: --title is ${#TITLE} characters; GitHub's limit is 256." >&2
  exit 1
fi
if [[ -n "$PARENT" ]] && ! [[ "$PARENT" =~ ^[1-9][0-9]*$ ]]; then
  echo "Error: --parent must be an issue number with no leading zeros, got: $PARENT" >&2
  exit 1
fi
if { [[ -n "$LOGIN" ]] && [[ -z "$NUMBER" ]]; } || { [[ -z "$LOGIN" ]] && [[ -n "$NUMBER" ]]; }; then
  echo "Error: --owner and --number go together." >&2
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
RESOLVED="$(gh_tasks_resolve "$LOGIN" "$NUMBER" "$REPO")" || RESOLVE_STATUS=$?
if [[ "$RESOLVE_STATUS" -ne 0 ]]; then
  if [[ "$RESOLVE_STATUS" -eq 44 ]]; then
    case "$(gh_tasks_resolve_blame "$LOGIN" "$NUMBER" "$REPO")" in
      (repo) echo "  There is no repository $REPO, or no access to it." >&2 ;;
      (*)    gh_tasks_board_origin "$SOURCE" "$LOGIN" "$NUMBER" "$REPO" ;;
    esac
  fi
  exit "$RESOLVE_STATUS"
fi

PROJECT_ID="$(gh_tasks_resolved "$RESOLVED" PROJECT)"
[[ -n "$PROJECT_ID" ]] || { echo "Error: no board $NUMBER under $LOGIN, or no access to it." >&2; exit 1; }
REPO_ID="$(gh_tasks_resolved "$RESOLVED" REPOID)"
[[ -n "$REPO_ID" ]] || { echo "Error: cannot read $REPO." >&2; exit 1; }
VIS="$(gh_tasks_resolved "$RESOLVED" REPOVIS)"
ISSUES_ON="$(gh_tasks_resolved "$RESOLVED" REPOISSUES)"
B_TITLE="$(gh_tasks_resolved "$RESOLVED" BOARDTITLE)"
B_URL="$(gh_tasks_resolved "$RESOLVED" BOARDURL)"
FIELDS_TOTAL="$(gh_tasks_resolved "$RESOLVED" FIELDSTOTAL)"
B_PUBLIC="$(gh_tasks_resolved "$RESOLVED" BOARDPUBLIC)"
FIELD_PAGE="$(gh_tasks_field_page)" || exit $?

if [[ "$ISSUES_ON" != "true" ]]; then
  echo "Error: $REPO has issues disabled, so a task cannot be created there." >&2
  echo "  Enable issues on it, or name another repository with --repo." >&2
  exit 1
fi

WARNINGS=""
add_warning() {
  [[ -n "$WARNINGS" ]] && WARNINGS="$WARNINGS,"
  WARNINGS="$WARNINGS$(gh_tasks_json_string "$1")"
}
[[ "$VIS" == "INTERNAL" ]] && add_warning "$REPO is INTERNAL, so this task is visible to everyone in the enterprise"
[[ "$FIELDS_TOTAL" -gt "$FIELD_PAGE" ]] \
  && add_warning "the board has $FIELDS_TOTAL fields; only the first $FIELD_PAGE were read, so a field beyond them cannot be named (raise GH_TASKS_FIELD_PAGE)"

# Everything is resolved before anything is created. A field name the board does
# not have, or a label the repository does not carry, then refuses while there
# is still no issue to delete.
STATUS_SET=0
P_STATUS=()
P_FID=()
P_KIND=()
P_NAME=()
P_VID=()
P_SHOWN=()
for spec in ${SETS[@]+"${SETS[@]}"}; do
  NAME="${spec%%=*}"
  VALUE="${spec#*=}"
  FOUND="$(gh_tasks_field_id "$RESOLVED" "$NAME")" || exit $?
  IFS=$'\t' read -r FID KIND CANON <<<"$FOUND"
  gh_tasks_field_writable "$CANON" "$KIND"
  gh_tasks_field_value "$RESOLVED" "$FID" "$KIND" "$CANON" "$VALUE" \
    "$REPO" "$LOGIN" "$NUMBER" "$SOURCE"
  # GitHub will not rename a board's built-in Status field, and no other field
  # may take the name in any case, so the name finds the field Auto-close watches.
  IS_STATUS=0
  [[ "$(printf '%s' "$CANON" | tr '[:upper:]' '[:lower:]')" == status ]] && IS_STATUS=1
  [[ "$IS_STATUS" -eq 1 ]] && STATUS_SET=1
  P_STATUS+=("$IS_STATUS")
  P_FID+=("$FID")
  P_KIND+=("$KIND")
  P_NAME+=("$CANON")
  P_VID+=("$GH_TASKS_VALUE_ID")
  P_SHOWN+=("$GH_TASKS_VALUE_SHOWN")
done

AUTOCLOSE=false
[[ "$STATUS_SET" -eq 1 ]] && AUTOCLOSE="$(gh_tasks_board_autocloses "$LOGIN" "$NUMBER")"
case "$AUTOCLOSE" in
  (true)       add_warning "board $NUMBER closes an issue when its Status reaches the done value (GitHub's Auto-close workflow), so setting Status can close the new task" ;;
  (unknown)    add_warning "board $NUMBER's workflow list does not show whether its Auto-close workflow is on, so setting Status may close the new task" ;;
  (unreadable) add_warning "could not read board $NUMBER's workflows, so whether setting Status can close the new task is unknown; a retry may settle it" ;;
esac
# Said ahead of a refusal as well as in the warnings, so a dry run that refuses
# still says the new task can be closed.
CLOSE_LINE=""
case "$AUTOCLOSE" in
  (true)       CLOSE_LINE="Setting Status can close the new task: board $NUMBER's Auto-close workflow is on, and closes an issue when Status reaches the done value." ;;
  (unknown)    CLOSE_LINE="Setting Status can close the new task: board $NUMBER's workflow list does not show whether Auto-close is on, and when it is, it closes an issue when Status reaches the done value." ;;
  (unreadable) CLOSE_LINE="Setting Status can close the new task: board $NUMBER's workflows could not be read, so whether Auto-close is on is unknown; a retry may settle it." ;;
esac
FIELD_WRITE=0
[[ ${#P_FID[@]} -gt 0 ]] && FIELD_WRITE=1
# GitHub's "Item added to project" workflow sets Status on a new item, so on a
# public board an add with no --field can still write a world-readable field.
ITEM_ADDED=false
[[ "$FIELD_WRITE" -eq 0 && "$B_PUBLIC" == true ]] \
  && ITEM_ADDED="$(gh_tasks_board_workflow "$LOGIN" "$NUMBER" "item added to project")"
ADDED_LINE=""
case "$ITEM_ADDED" in
  (true)
    ADDED_LINE="Adding the task sets its Status on board $NUMBER: the board's Item added to project workflow is on."
    add_warning "board $NUMBER is PUBLIC and its Item added to project workflow is on, so adding this task sets its Status where anyone can read it" ;;
  (unknown)
    ADDED_LINE="Adding the task may set its Status on board $NUMBER: its workflow list does not show whether Item added to project is on."
    add_warning "board $NUMBER is PUBLIC and its workflow list does not show whether Item added to project is on, so adding this task may set its Status where anyone can read it" ;;
  (unreadable)
    ADDED_LINE="Adding the task may set its Status on board $NUMBER: its workflows could not be read, so whether Item added to project is on is unknown; a retry may settle it."
    add_warning "board $NUMBER is PUBLIC and its workflows could not be read, so adding this task may set its Status where anyone can read it" ;;
esac
[[ "$ITEM_ADDED" != false ]] && FIELD_WRITE=1
gh_tasks_write_guard "$DECLARED" "$VIS" "$REPO" "$B_PUBLIC" 1 "$FIELD_WRITE" "$PUBLIC_OK" \
  "board $NUMBER under $LOGIN" "${CLOSE_LINE:-$ADDED_LINE}"

L_ARGS=()
L_NAMES=""
for label in ${LABELS[@]+"${LABELS[@]}"}; do
  LFOUND="$(gh_tasks_label_id "$RESOLVED" "$label" "$REPO")" || exit $?
  IFS=$'\t' read -r LID LNAME <<<"$LFOUND"
  L_ARGS+=(-f "labels[]=$LID")
  [[ -n "$L_NAMES" ]] && L_NAMES="$L_NAMES,"
  L_NAMES="$L_NAMES$(gh_tasks_json_string "$LNAME")"
done

PARENT_ARGS=()
if [[ -n "$PARENT" ]]; then
  PSTATUS=0
  PARENT_ID="$(gh_tasks_api -f owner="${REPO%%/*}" -f name="${REPO#*/}" -F num="$PARENT" \
    -f query='query($owner: String!, $name: String!, $num: Int!) {
      repository(owner: $owner, name: $name) { issue(number: $num) { id } }
    }' --jq '.data.repository.issue.id // ""')" || PSTATUS=$?
  # gh has already named the number it could not resolve; this says which
  # lookup wanted it. Nothing has been created yet, so there is nothing to
  # report as partial.
  if [[ "$PSTATUS" -eq 44 ]]; then
    echo "  $REPO has no issue #$PARENT to make the parent." >&2
    exit 44
  fi
  [[ "$PSTATUS" -eq 0 ]] || exit "$PSTATUS"
  if [[ -z "$PARENT_ID" ]]; then
    echo "Error: $REPO has no issue #$PARENT to make the parent." >&2
    exit 44
  fi
  PARENT_ARGS=(-f "parent=$PARENT_ID")
fi

PLANNED=""
record() {
  [[ -n "$PLANNED" ]] && PLANNED="$PLANNED,"
  PLANNED="$PLANNED$1"
}
for ((i = 0; i < ${#P_FID[@]}; i++)); do
  record "{\"field\": $(gh_tasks_json_string "${P_NAME[$i]}"), \"value\": $(gh_tasks_json_string "${P_SHOWN[$i]}")}"
done

emit() {
  printf '{\n'
  printf '  "action": "add",\n'
  printf '  "dryRun": %s,\n' "$([[ "$DRY" -eq 1 ]] && echo true || echo false)"
  printf '  "board": {"owner": "%s", "number": %s, "title": %s, "url": %s},\n' \
    "$LOGIN" "$NUMBER" "${B_TITLE:-null}" "${B_URL:-null}"
  printf '  "discovery": {"source": "%s", "declaredVisibility": "%s"},\n' "$SOURCE" "$DECLARED"
  printf '  "repo": "%s",\n' "$REPO"
  printf '  "visibility": "%s",\n' "$VIS"
  printf '  "issue": %s,\n' "${1:-null}"
  printf '  "url": %s,\n' "${2:-null}"
  printf '  "title": %s,\n' "$(gh_tasks_json_string "$TITLE")"
  printf '  "state": %s,\n' "${4:-null}"
  printf '  "onBoard": %s,\n' "${3:-null}"
  printf '  "parent": %s,\n' "${PARENT:-null}"
  printf '  "labels": [%s],\n' "$L_NAMES"
  printf '  "fields": [%s],\n' "$PLANNED"
  printf '  "warnings": [%s]\n' "$WARNINGS"
  printf '}\n'
}

if [[ "$DRY" -eq 1 ]]; then
  emit
  exit 0
fi

# Defined before the create is sent, since the create can land before its
# answer is read, so an interrupt from here on says what it may have left.
NEW_NUM=""
NEW_URL=""
CREATED=""
APPLIED=""
APPLIED_N=0
PENDING_FIELD=""
STATUS_SENT=0
STATUS_PENDING=0
report_created() {
  local bare="${NEW_URL%\"}"
  echo "Task #$NEW_NUM was created: ${bare#\"}" >&2
}
# The board can close the task with no note once its Status is set, so a run
# that stops after that says so.
autoclose_note() {
  [[ "$AUTOCLOSE" != false ]] || return 0
  if [[ "$STATUS_SENT" -eq 1 ]]; then
    echo "  The board's Status field was set, so board $NUMBER's Auto-close workflow may still close #$NEW_NUM." >&2
  elif [[ "$STATUS_PENDING" -eq 1 ]]; then
    echo "  The board's Status field may have been set, so board $NUMBER's Auto-close workflow may close #$NEW_NUM." >&2
  fi
}
report_partial() {
  if [[ -z "$NEW_NUM" ]]; then
    NEW_NUM="$(gh_tasks_resolved "$CREATED" NUM)"
    NEW_URL="$(gh_tasks_resolved "$CREATED" URL)"
  fi
  if [[ -z "$NEW_NUM" ]]; then
    echo "It stopped while creating the task, so a task may have been created in $REPO." >&2
    echo "  Check $REPO before running this again." >&2
    return 0
  fi
  report_created
  echo "  It stopped before finishing. Fields set: ${APPLIED:-none}." >&2
  [[ -n "$PENDING_FIELD" ]] \
    && echo "  '$PENDING_FIELD' was being set when it stopped, and may or may not have landed." >&2
  [[ "$APPLIED_N" -lt "${#P_FID[@]}" ]] \
    && echo "  Set the rest with: gh_tasks_update.sh $NEW_NUM" >&2
  autoclose_note
}

CREATE_STATUS=0
CREATED="$(gh_tasks_api \
  -f repo="$REPO_ID" -f title="$TITLE" -f body="$BODY" \
  -f "projects[]=$PROJECT_ID" \
  ${L_ARGS[@]+"${L_ARGS[@]}"} ${PARENT_ARGS[@]+"${PARENT_ARGS[@]}"} \
  -f query='mutation($repo: ID!, $title: String!, $body: String!, $projects: [ID!]!,
                     $labels: [ID!] = [], $parent: ID = null) {
    createIssue(input: {repositoryId: $repo, title: $title, body: $body,
                        projectV2Ids: $projects, labelIds: $labels,
                        parentIssueId: $parent}) {
      issue {
        id
        number
        url
      }
    }
  }' \
  --jq '(.data.createIssue.issue) as $i |
        "NUM\t\($i.number // "")",
        "URL\t\($i.url | tojson)",
        "IID\t\($i.id // "")"')" || CREATE_STATUS=$?
[[ "$CREATE_STATUS" -eq 0 ]] || exit "$CREATE_STATUS"

NEW_NUM="$(gh_tasks_resolved "$CREATED" NUM)"
NEW_URL="$(gh_tasks_resolved "$CREATED" URL)"
NEW_ID="$(gh_tasks_resolved "$CREATED" IID)"
if [[ -z "$NEW_NUM" ]]; then
  echo "Error: the issue may have been created but GitHub returned no number for it." >&2
  echo "  Check $REPO before running this again." >&2
  exit 1
fi

# The issue exists from here on, so nothing below may fail silently: every exit
# names it first.
# projectV2Ids above does place the issue on the board, but the created issue's
# own projectItems come back empty in that same response, so the item ID has to
# be asked for separately. Adding an issue a board already holds answers with
# the item it already has -- but only once the placing has settled. In the window
# right after the create it can instead answer UNPROCESSABLE, "Content already
# exists in this project", carrying no data.
#
# Reading the item back from the issue recovers that, and is best effort rather
# than a guarantee: the read sits in the same settling window as the add it
# recovers from, so it can answer without this project for the same reason. A
# status of 44, 77 or 127 skips it -- the question could not be asked at all, and
# asking a different one repeats the refusal instead of answering it.
ITEM_ID=""
if [[ -n "$NEW_ID" ]]; then
  ITEM_STATUS=0
  ITEM_ID="$(gh_tasks_api -f project="$PROJECT_ID" -f content="$NEW_ID" \
    -f query='mutation($project: ID!, $content: ID!) {
      addProjectV2ItemById(input: {projectId: $project, contentId: $content}) {
        item { id }
      }
    }' --jq '.data.addProjectV2ItemById.item.id // empty')" || ITEM_STATUS=$?
  if [[ -z "$ITEM_ID" && "$ITEM_STATUS" -ne 44 && "$ITEM_STATUS" -ne 77 && "$ITEM_STATUS" -ne 127 ]]; then
    PLACED="$(gh_tasks_api -f content="$NEW_ID" \
      -f query='query($content: ID!) {
        node(id: $content) {
          ... on Issue {
            projectItems(first: 100) { nodes { id project { id } } }
          }
        }
      }' --jq '.data.node.projectItems.nodes[]? | "\(.project.id)\t\(.id)"')" || ITEM_STATUS=$?
    # The board is matched here rather than inside the filter so the id travels
    # as data, the way gh_tasks_label_id passes the name it is looking for.
    ITEM_ID="$(printf '%s\n' "$PLACED" \
      | awk -F'\t' -v want="$PROJECT_ID" '$1 == want { print $2; exit }')"
    if [[ -n "$ITEM_ID" ]]; then
      ITEM_STATUS=0
      add_warning "the add reported this task's item already present, so the item was read back; the error printed above is that report, not a failure to place it"
    fi
  fi
fi

if [[ -z "$ITEM_ID" ]]; then
  if [[ "${#P_FID[@]}" -gt 0 ]]; then
    report_created
    echo "  Its item on board $NUMBER under $LOGIN could not be read, so its" >&2
    echo "  fields were not set. Set them with: gh_tasks_update.sh $NEW_NUM" >&2
    STATUS="${ITEM_STATUS:-1}"
    [[ "$STATUS" -ne 0 ]] || STATUS=1
    exit "$STATUS"
  fi
  add_warning "the new task's item on board $NUMBER under $LOGIN could not be read, so whether its fields can be set is unsettled"
fi

if [[ -n "$ITEM_ID" && "${#P_FID[@]}" -gt 0 ]]; then
  for ((i = 0; i < ${#P_FID[@]}; i++)); do
    STATUS=0
    [[ "${P_STATUS[$i]}" -eq 1 ]] && STATUS_PENDING=1
    PENDING_FIELD="${P_NAME[$i]}"
    OUT="$(gh_tasks_field_write "$PROJECT_ID" "$ITEM_ID" "${P_FID[$i]}" "${P_KIND[$i]}" "${P_VID[$i]}")" || STATUS=$?
    if [[ "$STATUS" -ne 0 ]] || [[ -z "$OUT" ]]; then
      report_created
      echo "  Setting '${P_NAME[$i]}' failed. Fields set before it: ${APPLIED:-none}." >&2
      autoclose_note
      [[ "$STATUS" -ne 0 ]] || STATUS=1
      exit "$STATUS"
    fi
    if [[ "${P_STATUS[$i]}" -eq 1 ]]; then
      STATUS_SENT=1
      STATUS_PENDING=0
    fi
    PENDING_FIELD=""
    [[ -n "$APPLIED" ]] && APPLIED="$APPLIED, "
    APPLIED="$APPLIED${P_NAME[$i]}"
    APPLIED_N=$((APPLIED_N + 1))
  done
fi

NEW_STATE='"OPEN"'
if [[ "$STATUS_SET" -eq 1 && "$AUTOCLOSE" != false ]]; then
  NOW="$(gh_tasks_await_close "$REPO" "$NEW_NUM")"
  if [[ "$NOW" == CLOSED ]]; then
    NEW_STATE='"CLOSED"'
    add_warning "#$NEW_NUM is now CLOSED, most likely by board $NUMBER's Auto-close workflow answering its Status; no note says why"
  elif [[ -z "$NOW" ]]; then
    NEW_STATE=null
    add_warning "could not read #$NEW_NUM's state after its fields were set, so whether the board closed it is unknown"
  fi
fi

emit "$NEW_NUM" "${NEW_URL:-null}" "$([[ -n "$ITEM_ID" ]] && echo true || echo false)" "$NEW_STATE"
