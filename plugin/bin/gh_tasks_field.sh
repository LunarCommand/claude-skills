#!/usr/bin/env bash
# Adds one option to a board's single-select field.
# Usage: gh_tasks_field.sh --field "Name" --add-option "value"
#                          [--color COLOR] [--description "..."]
#                          [--repo owner/name] [--owner login --number N]
#                          [--dry-run] [--public-ok]
set -euo pipefail

COLORS="GRAY BLUE GREEN YELLOW ORANGE RED PINK PURPLE"

usage() {
  cat <<USAGE
Usage: gh_tasks_field.sh --field "Name" --add-option "value" [options]

Adds one option to a single-select field on the board, such as a new release
bucket or a new status, and prints the field's options afterwards as JSON.

Options:
  --field "Name"         the single-select field, matched exactly and then
                         ignoring case
  --add-option "value"   the option to add
  --color COLOR          its colour, one of: $COLORS
                         (default: GRAY)
  --description "..."    its description (default: none)
  --repo owner/name      the repository the board is found for (default: the
                         current one)
  --owner login          board owner, skipping discovery
  --number N             board number, skipping discovery
  --dry-run              resolve and print what would be sent, writing nothing
  --public-ok            permit adding an option to a PUBLIC board
  -h, --help             this text

An option the field already has, matched ignoring case, is refused. So is a
blank name, one on more than one line, and one that starts or ends with a
space.

GitHub replaces a field's whole option list whenever it changes. Every existing
option is sent back with its ID, colour and description, which is what keeps the
items holding it, and the list GitHub returns is checked against the one read
before. An existing option that comes back missing or renamed is named and the
script exits 1: items that held it may have lost their value. An edit someone
else makes to the field's options between the read and the write is lost.

An option is as public as the board: one added to a PUBLIC board is
world-readable, so that needs --public-ok, and a private board does not,
whatever the repository.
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

FIELD=""
OPTION=""
HAVE_OPTION=0
COLOR=GRAY
DESC=""
REPO=""
LOGIN=""
NUMBER=""
DRY=0
PUBLIC_OK=0
SENDING=0

# A signal while the update is in flight leaves it unknown whether it landed.
interrupted() {
  if [[ "$SENDING" -eq 1 ]]; then
    echo "Stopped while the update was being sent, so whether '$OPTION' was added is" >&2
    echo "  unknown. Run the same command with --dry-run: it refuses an option that" >&2
    echo "  now exists." >&2
  fi
  gh_tasks_cleanup
  exit "$1"
}
trap 'gh_tasks_cleanup' EXIT
trap 'interrupted 130' INT
trap 'interrupted 143' TERM

# Read by gh_tasks_need_value: a flag written where a value belongs is refused
# rather than consumed as that value.
GH_TASKS_FLAGS="--field --add-option --color --description --repo --owner --number --dry-run --public-ok"

while [[ $# -gt 0 ]]; do
  case "$1" in
    (--field)       gh_tasks_need_value --field $# "${2:-}" "$GH_TASKS_FLAGS"; FIELD="$2"; shift 2 ;;
    (--add-option)  gh_tasks_need_value --add-option $# "${2:-}" "$GH_TASKS_FLAGS"; OPTION="$2"; HAVE_OPTION=1; shift 2 ;;
    (--color)       gh_tasks_need_value --color $# "${2:-}" "$GH_TASKS_FLAGS"; COLOR="$2"; shift 2 ;;
    (--description) gh_tasks_need_value --description $# "${2:-}" "$GH_TASKS_FLAGS"; DESC="$2"; shift 2 ;;
    (--repo)        gh_tasks_need_value --repo $# "${2:-}" "$GH_TASKS_FLAGS"; REPO="$2"; shift 2 ;;
    (--owner)       gh_tasks_need_value --owner $# "${2:-}" "$GH_TASKS_FLAGS"; LOGIN="$2"; shift 2 ;;
    (--number)      gh_tasks_need_value --number $# "${2:-}" "$GH_TASKS_FLAGS"; NUMBER="$2"; shift 2 ;;
    (--dry-run)     DRY=1; shift ;;
    (--public-ok)   PUBLIC_OK=1; shift ;;
    (*) echo "Error: unrecognised argument '$1'" >&2; usage >&2; exit 1 ;;
  esac
done

if [[ -z "$FIELD" ]]; then
  echo "Error: --field is required: name the single-select field to add to." >&2
  exit 1
fi
if [[ "$HAVE_OPTION" -eq 0 ]]; then
  echo "Error: --add-option is required: name the option to add." >&2
  exit 1
fi
if [[ -z "${OPTION//[[:space:]]/}" ]]; then
  echo "Error: --add-option is blank. Nothing was written." >&2
  exit 1
fi
if [[ "$OPTION" == *$'\n'* || "$OPTION" == *$'\r'* ]]; then
  echo "Error: --add-option spans more than one line; an option is one line." >&2
  echo "  Nothing was written." >&2
  exit 1
fi
if [[ "$OPTION" =~ ^[[:space:]] || "$OPTION" =~ [[:space:]]$ ]]; then
  echo "Error: --add-option starts or ends with a space, which would make it hard" >&2
  echo "  to name later. Nothing was written." >&2
  exit 1
fi
COLOR="$(printf '%s' "$COLOR" | tr '[:lower:]' '[:upper:]')"
case " $COLORS " in
  (*" $COLOR "*) ;;
  (*) echo "Error: --color must be one of: $COLORS" >&2; exit 1 ;;
esac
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

STATUS=0
RESOLVED="$(gh_tasks_resolve "$LOGIN" "$NUMBER" "$REPO")" || STATUS=$?
if [[ "$STATUS" -ne 0 ]]; then
  if [[ "$STATUS" -eq 44 ]]; then
    case "$(gh_tasks_resolve_blame "$LOGIN" "$NUMBER" "$REPO")" in
      (repo)  echo "  There is no repository $REPO, or no access to it." >&2 ;;
      (*)     gh_tasks_board_origin "$SOURCE" "$LOGIN" "$NUMBER" "$REPO" ;;
    esac
  fi
  exit "$STATUS"
fi

PROJECT_ID="$(gh_tasks_resolved "$RESOLVED" PROJECT)"
[[ -n "$PROJECT_ID" ]] || { echo "Error: no board $NUMBER under $LOGIN, or no access to it." >&2; exit 1; }
VIS="$(gh_tasks_resolved "$RESOLVED" REPOVIS)"
B_TITLE="$(gh_tasks_resolved "$RESOLVED" BOARDTITLE)"
B_URL="$(gh_tasks_resolved "$RESOLVED" BOARDURL)"
B_PUBLIC="$(gh_tasks_resolved "$RESOLVED" BOARDPUBLIC)"
FIELDS_TOTAL="$(gh_tasks_resolved "$RESOLVED" FIELDSTOTAL)"
FIELD_PAGE="$(gh_tasks_field_page)" || exit $?

FOUND="$(gh_tasks_field_id "$RESOLVED" "$FIELD")" || exit $?
IFS=$'\t' read -r FID KIND CANON <<<"$FOUND"
case "$KIND" in
  (SINGLE_SELECT) ;;
  (MULTI_SELECT)
    echo "Error: '$CANON' is a multi-select field; adding options to one is not implemented." >&2
    exit 1 ;;
  (ITERATION)
    echo "Error: '$CANON' is an iteration field. Its values are iterations, which are" >&2
    echo "  set in the board's field settings rather than added as options." >&2
    exit 1 ;;
  (*)
    echo "Error: '$CANON' is a $KIND field, which has no options to add to." >&2
    exit 1 ;;
esac

BEFORE="$(gh_tasks_field_options "$FID")" || exit $?
if [[ -z "$(gh_tasks_resolved "$BEFORE" FIELDNODE)" ]]; then
  echo "Error: field '$CANON' could not be read from board $NUMBER under $LOGIN." >&2
  echo "  It may have been deleted since the board was read. Nothing was written." >&2
  exit 1
fi

if TAKEN="$(gh_tasks_option_taken "$BEFORE" "$FID" "$OPTION")"; then
  if [[ "$TAKEN" == "$OPTION" ]]; then
    echo "Error: field '$CANON' already has an option named '$TAKEN'. Nothing was written." >&2
  else
    echo "Error: field '$CANON' already has '$TAKEN', which differs from '$OPTION' only" >&2
    echo "  in case. Nothing was written." >&2
  fi
  exit 1
fi

# An option is board metadata, as public as the board, and nothing is written to
# any issue.
gh_tasks_write_guard "$DECLARED" "$VIS" "$REPO" "$B_PUBLIC" 0 1 "$PUBLIC_OK" "board $NUMBER under $LOGIN"

WARNINGS=""
add_warning() {
  [[ -n "$WARNINGS" ]] && WARNINGS="$WARNINGS,"
  WARNINGS="$WARNINGS$(gh_tasks_json_string "$1")"
}
[[ "$FIELDS_TOTAL" -gt "$FIELD_PAGE" ]] \
  && add_warning "the board has $FIELDS_TOTAL fields; only the first $FIELD_PAGE were read, so a field beyond them cannot be named (raise GH_TASKS_FIELD_PAGE)"

# The names of field $FID's options in OPTION lines $1, as a JSON list.
option_names() {
  local out="" line
  while IFS= read -r line; do
    [[ "$line" == "OPTION"$'\t'"$FID"$'\t'* ]] || continue
    line="${line#OPTION$'\t'"$FID"$'\t'}"
    out="$out${out:+, }$(gh_tasks_json_string "${line#*$'\t'}")"
  done <<<"$1"
  printf '%s' "$out"
}

BODY="$(gh_tasks_option_body "$FID" "$BEFORE" "$OPTION" "$COLOR" "$DESC")"
SHOWN="$OPTION"
if [[ "$DRY" -eq 1 ]]; then
  NAMES="$(option_names "$BEFORE")"
  NAMES="$NAMES${NAMES:+, }$(gh_tasks_json_string "$OPTION")"
else
  STATUS=0
  SENDING=1
  AFTER="$(gh_tasks_api --input - \
    --jq "(.data.updateProjectV2Field.projectV2Field) as \$n | $GH_TASKS_OPTIONS_JQ" <<<"$BODY")" || STATUS=$?
  SENDING=0
  if [[ "$STATUS" -ne 0 ]]; then
    if [[ "$STATUS" -ne 77 ]]; then
      echo "  Whether '$OPTION' was added is unknown if the request reached GitHub." >&2
      echo "  Run the same command with --dry-run: it refuses an option that now exists." >&2
    fi
    exit "$STATUS"
  fi

  CSTATUS=0
  CHECK="$(gh_tasks_option_check "$FID" "$BEFORE" "$AFTER")" || CSTATUS=$?
  if [[ "$CSTATUS" -ne 0 ]]; then
    echo "Error: the options GitHub returned for '$CANON' are not the ones it had plus '$OPTION':" >&2
    while IFS=$'\t' read -r kind _ old new; do
      case "$kind" in
        (LOST)    echo "  '$old' is gone, so items that held it have lost that value." >&2 ;;
        (RENAMED) echo "  '$old' now reads '$new'." >&2 ;;
        (NONEW)   echo "  '$OPTION' is not among them." >&2 ;;
      esac
    done <<<"$CHECK"
    echo "  Check the field in the board's settings before changing it again." >&2
    exit 1
  fi
  NEW_COUNT=0
  while IFS=$'\t' read -r kind _ old; do
    [[ "$kind" == NEW ]] || continue
    NEW_COUNT=$((NEW_COUNT + 1))
    if [[ "$NEW_COUNT" -eq 1 ]]; then SHOWN="$old"; fi
  done <<<"$CHECK"
  if [[ "$NEW_COUNT" -gt 1 ]]; then
    add_warning "$NEW_COUNT options appeared rather than one, so another change to '$CANON' landed at the same time"
  elif [[ "$SHOWN" != "$OPTION" ]]; then
    add_warning "GitHub stored the option as '$SHOWN'"
  fi
  NAMES="$(option_names "$AFTER")"
fi

printf '{\n'
printf '  "action": "add-option",\n'
printf '  "dryRun": %s,\n' "$([[ "$DRY" -eq 1 ]] && echo true || echo false)"
printf '  "board": {"owner": "%s", "number": %s, "title": %s, "url": %s, "public": %s},\n' \
  "$LOGIN" "$NUMBER" "${B_TITLE:-null}" "${B_URL:-null}" "${B_PUBLIC:-false}"
printf '  "discovery": {"source": "%s", "declaredVisibility": "%s"},\n' "$SOURCE" "$DECLARED"
printf '  "repo": "%s",\n' "$REPO"
printf '  "field": %s,\n' "$(gh_tasks_json_string "$CANON")"
printf '  "%s": [{"option": %s, "color": "%s", "description": %s}],\n' \
  "$([[ "$DRY" -eq 1 ]] && echo planned || echo applied)" \
  "$(gh_tasks_json_string "$SHOWN")" "$COLOR" "$(gh_tasks_json_string "$DESC")"
printf '  "options": [%s],\n' "$NAMES"
printf '  "warnings": [%s]\n' "$WARNINGS"
printf '}\n'
