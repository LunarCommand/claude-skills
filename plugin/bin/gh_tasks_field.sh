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
  --owner login          board owner, skipping discovery; the repository is
                         still read, from --repo or the current one
  --number N             board number, skipping discovery
  --dry-run              resolve and print what would be sent, writing nothing
  --public-ok            permit adding an option to a PUBLIC board
  -h, --help             this text

An option the field already has, matched ignoring case, is refused. So is a
blank name, one on more than one line, one holding a control character such as
a tab, and one that starts or ends with a space. A description may hold tabs and
line breaks, and no other control character.

GitHub replaces a field's whole option list whenever it changes. Every existing
option is sent back with its ID, colour and description, which is what keeps the
items holding it, and the list GitHub returns is checked against the one read
before. When the request fails, or GitHub's answer cannot be read, the field is
read again and checked the same way. The script exits 1, naming the option, when:
  - an existing option is gone: items that held it have lost that value
  - one was renamed, or its colour or description changed: its items keep it
  - the new option is not there: nothing was added
A new option this run did not add is named as well. A fresh read shows the
field at that moment, and GitHub may still apply a failed request after it, so
a retry starts with --dry-run, which refuses an option that now exists.
Run one at a time. Two runs at once each replace the list, and the later one
deletes the option the earlier one added; so does any edit to the field's
options made between this script's read and its write.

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
PHASE=""
WHAT=""

# A signal while the update is in flight leaves it unknown whether it landed, and
# one after it landed leaves the check of the other options unfinished. A dry
# run cannot settle either, since it cannot see an option that went missing.
interrupted() {
  case "$PHASE" in
    (sending)
      echo "Stopped while the update was being sent, so whether '$OPTION' was added," >&2
      echo "  and whether the field's other options are intact, is unknown. Check the" >&2
      echo "  field in the board's settings before changing it again." >&2 ;;
    (rereading)
      echo "Stopped while reading the field again after $WHAT, so whether '$OPTION'" >&2
      echo "  was added, and whether the field's other options are intact, is unknown." >&2
      echo "  Check the field in the board's settings before changing it again." >&2 ;;
    (checking)
      echo "Stopped while checking the field's options, so whether '$OPTION' was added," >&2
      echo "  and whether the others are intact, is not confirmed. Check the field in" >&2
      echo "  the board's settings before changing it again." >&2 ;;
    (done)
      echo "Stopped after '$OPTION' was added and the field's other options were" >&2
      echo "  checked, before the result was printed." >&2 ;;
  esac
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
case "$(gh_tasks_option_name_fault "$OPTION")" in
  (blank)
    echo "Error: --add-option is blank. Nothing was written." >&2
    exit 1 ;;
  (lines)
    echo "Error: --add-option spans more than one line; an option is one line." >&2
    echo "  Nothing was written." >&2
    exit 1 ;;
  (control)
    echo "Error: --add-option holds a control character, such as a tab; an option" >&2
    echo "  name is plain text. Nothing was written." >&2
    exit 1 ;;
  (edges)
    echo "Error: --add-option starts or ends with a space, which would make it hard" >&2
    echo "  to name later. Nothing was written." >&2
    exit 1 ;;
esac
# gh_tasks_json_string drops these, so the description sent would not be the
# one given.
if [[ "$(printf '%s.' "$DESC" | tr -d '\001-\010\013\014\016-\037\177')" != "$DESC." ]]; then
  echo "Error: --description holds a control character other than a tab or a line" >&2
  echo "  break. Nothing was written." >&2
  exit 1
fi
COLOR="$(printf '%s' "$COLOR" | tr '[:lower:]' '[:upper:]')"
COLOR_OK=0
for c in $COLORS; do
  if [[ "$COLOR" == "$c" ]]; then COLOR_OK=1; fi
done
if [[ "$COLOR_OK" -eq 0 ]]; then
  echo "Error: --color must be one of: $COLORS" >&2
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

# Every later step keeps only the lines for $FID, so a read of any other node
# would send a list holding no existing option, and GitHub would delete them all.
BEFORE="$(gh_tasks_field_options "$FID")" || exit $?
if [[ "$(gh_tasks_resolved "$BEFORE" FIELDNODE)" != "$FID" ]]; then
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
  PHASE=sending
  AFTER="$(gh_tasks_api --input - \
    --jq "(.data.updateProjectV2Field.projectV2Field) as \$n | $GH_TASKS_OPTIONS_JQ" <<<"$BODY")" || STATUS=$?
  if [[ "$STATUS" -eq 77 ]]; then PHASE=""; exit 77; fi
  WHAT="the update failed"
  if [[ "$STATUS" -eq 0 ]]; then WHAT="GitHub's answer to the update could not be read"; fi

  # A failed request may still have landed, and GitHub applies the replace whole,
  # so the field is read as it now stands and checked like an answer would be.
  REREAD=0
  if [[ "$STATUS" -ne 0 || "$(gh_tasks_resolved "$AFTER" FIELDNODE)" != "$FID" ]]; then
    REREAD=1
    PHASE=rereading
    RSTATUS=0
    AFTER="$(gh_tasks_field_options "$FID")" || RSTATUS=$?
    if [[ "$RSTATUS" -ne 0 || "$(gh_tasks_resolved "$AFTER" FIELDNODE)" != "$FID" ]]; then
      PHASE=""
      echo "Error: $WHAT, and the field could not be read afterwards, so whether" >&2
      echo "  '$OPTION' was added, and whether the field's other options are intact," >&2
      echo "  is unknown. Check '$CANON' in the board's settings before changing it" >&2
      echo "  again." >&2
      exit 1
    fi
  fi
  PHASE=checking

  CSTATUS=0
  CHECK="$(gh_tasks_option_check "$FID" "$BEFORE" "$AFTER")" || CSTATUS=$?
  # GitHub's answer holds only the list that was sent, so its one new option is
  # this run's however GitHub spelled it. A fresh read can also hold an option
  # someone else added, so there only the name counts.
  LOOSE=loose
  if [[ "$REREAD" -eq 1 ]]; then LOOSE=""; fi
  OURS=""
  OTHERS=""
  while IFS=$'\t' read -r kind name; do
    case "$kind" in
      (OURS)  OURS="$name" ;;
      (OTHER) OTHERS="$OTHERS${OTHERS:+, }'$name'" ;;
    esac
  done <<<"$(gh_tasks_option_ours "$CHECK" "$OPTION" "$LOOSE")"
  LATER="GitHub may still apply the request after this, so run again with --dry-run before retrying: it refuses an option that now exists."
  if [[ "$REREAD" -eq 1 && "$CHECK" == NONEW ]]; then
    PHASE=""
    echo "Error: $WHAT, and a fresh read of '$CANON' just now shows it as it was:" >&2
    echo "  '$OPTION' was not added and nothing else changed. $LATER" >&2
    exit 1
  fi
  if [[ "$CSTATUS" -ne 0 || -z "$OURS" ]]; then
    PHASE=""
    if [[ "$REREAD" -eq 1 ]]; then
      echo "Error: $WHAT, and a fresh read of '$CANON' does not show the options it" >&2
      echo "  had plus '$OPTION':" >&2
    else
      echo "Error: the options GitHub returned for '$CANON' are not the ones it had plus '$OPTION':" >&2
    fi
    old=""
    while IFS=$'\t' read -r kind _ name; do
      case "$kind" in
        (LOST)      echo "  '$name' is gone, so items that held it have lost that value." >&2 ;;
        (RENAMED)   old="$name" ;;
        (RENAMEDTO) echo "  '$old' now reads '$name'; its items keep it." >&2 ;;
        (CHANGED)   echo "  '$name' kept its name, but its colour or description changed." >&2 ;;
      esac
    done <<<"$CHECK"
    if [[ -z "$OURS" ]]; then
      echo "  '$OPTION' is not among them, so it was not added." >&2
      if [[ "$REREAD" -eq 1 ]]; then echo "  $LATER" >&2; fi
    fi
    if [[ -n "$OTHERS" ]]; then echo "  $OTHERS appeared, which this run did not add." >&2; fi
    echo "  Check the field in the board's settings before changing it again." >&2
    exit 1
  fi
  PHASE="done"
  if [[ "$REREAD" -eq 1 ]]; then
    add_warning "$WHAT, but a fresh read of the field shows '$OPTION' added and the other options as they were"
  fi
  if [[ -n "$OTHERS" ]]; then
    add_warning "$OTHERS also appeared on the field, which this run did not add"
  fi
  SHOWN="$OURS"
  if [[ "$SHOWN" != "$OPTION" ]]; then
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
PHASE=""
