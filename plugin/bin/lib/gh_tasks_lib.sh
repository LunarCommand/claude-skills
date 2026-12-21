# shellcheck shell=bash
# Shared helpers for the gh_tasks_* scripts: dependency preflight, board
# discovery, the GraphQL documents, and the field-value decoding both readers
# share.
#
# Sourced by explicit path because bin/lib/ is not a PATH entry -- see
# require_cmd.sh for why the helpers live there rather than in bin/.
#
# Reads go through GraphQL rather than `gh project`, for three reasons measured
# against a live board: one query returns the board's field list, its items in
# board order, and each item's repo visibility together; `fieldValues` is a list
# keyed by field name, where `gh project item-list --format json` omits an unset
# field's key entirely; and `pageInfo` makes truncation explicit, where
# item-list silently returns 30 of 33 while reporting totalCount 33.
#
# Nothing here parses JSON with a regex. Every value the scripts need arrives on
# its own tagged line from gh's own jq engine, because a board title or field
# name is free text from GitHub: a field named `Est [days]` against a
# bracket-terminated pattern truncated a JSON array mid-string and the script
# reported success.

# A value whose type has no fragment here serialises as {} with a null field
# name, which the item filter counts rather than drops -- the gap has to be
# visible, because SKILL.md tells the model an absent field means no value.
# PullRequest and Reviewer values are deliberately not decoded: they describe
# pull-request items rather than tasks, and the count reports them.
GH_TASKS_FIELD_VALUES='
                __typename
                ... on ProjectV2ItemFieldTextValue { text field { ... on ProjectV2FieldCommon { name } } }
                ... on ProjectV2ItemFieldNumberValue { number field { ... on ProjectV2FieldCommon { name } } }
                ... on ProjectV2ItemFieldDateValue { date field { ... on ProjectV2FieldCommon { name } } }
                ... on ProjectV2ItemFieldSingleSelectValue { name field { ... on ProjectV2FieldCommon { name } } }
                ... on ProjectV2ItemFieldIterationValue { title startDate duration field { ... on ProjectV2FieldCommon { name } } }
                ... on ProjectV2ItemFieldMilestoneValue { milestone { title } field { ... on ProjectV2FieldCommon { name } } }
                ... on ProjectV2ItemFieldRepositoryValue { repository { nameWithOwner } field { ... on ProjectV2FieldCommon { name } } }
                ... on ProjectV2ItemFieldMultiSelectValue { options { name } field { ... on ProjectV2FieldCommon { name } } }
                ... on ProjectV2ItemFieldLabelValue { labels(first: 20) { totalCount nodes { name } } field { ... on ProjectV2FieldCommon { name } } }
                ... on ProjectV2ItemFieldUserValue { users(first: 20) { totalCount nodes { login } } field { ... on ProjectV2FieldCommon { name } } }'

# The project owner may be a user or an organization. `repositoryOwner` returns
# the RepositoryOwner interface and ProjectV2Owner carries projectV2(number:),
# so one inline fragment covers both and no caller has to know which it has.
# shellcheck disable=SC2034  # read by the gh_tasks_* scripts that source this
GH_TASKS_BOARD_QUERY='query($login: String!, $num: Int!, $first: Int!, $after: String) {
  repositoryOwner(login: $login) {
    ... on ProjectV2Owner {
      projectV2(number: $num) {
        number
        title
        url
        fields(first: __FIELDPAGE__) {
          totalCount
          nodes { ... on ProjectV2FieldCommon { name dataType } }
        }
        items(first: $first, after: $after) {
          totalCount
          pageInfo { hasNextPage endCursor }
          nodes {
            fieldValues(first: __FIELDPAGE__) {
              totalCount
              nodes {__FIELDVALUES__
              }
            }
            content {
              ... on Issue {
                number
                title
                state__ISSUESTATUS__
                url
                closedAt
                updatedAt
                repository { nameWithOwner visibility }
                labels(first: 20) { totalCount nodes { name } }
                assignees(first: 10) { totalCount nodes { login } }
                parent { number }
                subIssues(first: 20) { totalCount nodes { number } }
              }
            }
          }
        }
      }
    }
  }
}'

# One item, normalised. Every field read goes through this: a field with no
# value for an item is absent from the list, so a caller indexing a name
# directly would get null for most of a board rather than an error showing the
# bug.
#
# `truncated` names each connection that was capped, because a 20-element
# subIssues array is otherwise indistinguishable from an epic with 30 children,
# and the model is told never to report a partial read as the whole.
# shellcheck disable=SC2034  # read by the gh_tasks_* scripts that source this
GH_TASKS_ITEM_JQ='
  (.fieldValues.nodes // []) as $fv |
  {
    issue:      (.content.number // null),
    title:      (.content.title // null),
    state:      (.content.state // null),
    closedAt:   (.content.closedAt // null),
    updatedAt:  (.content.updatedAt // null),
    url:        (.content.url // null),
    issueStatus: (if (.content.status // null) == null then null
                  else {name: .content.status.name, category: (.content.status.category.key // null)} end),
    repo:       (.content.repository.nameWithOwner // null),
    visibility: (.content.repository.visibility // null),
    labels:     [(.content.labels.nodes // [])[].name],
    assignees:  [(.content.assignees.nodes // [])[].login],
    parent:     (.content.parent.number // null),
    subIssues:  [(.content.subIssues.nodes // [])[].number],
    fields:     ([$fv[]
                  | select(.field.name != null)
                  | {(.field.name): (
                      if   .text       != null then .text
                      elif .number     != null then .number
                      elif .date       != null then .date
                      elif .name       != null then .name
                      elif .title      != null then .title
                      elif .milestone  != null then .milestone.title
                      elif .repository != null then .repository.nameWithOwner
                      elif .options    != null then [.options[].name]
                      elif .labels     != null then [(.labels.nodes // [])[].name]
                      elif .users      != null then [(.users.nodes // [])[].login]
                      else null end)}]
                 | add // {}),
    fieldsUndecoded: ([$fv[] | select(.field.name == null)] | length),
    truncated:  ([
                  (if ((.content.labels.totalCount // 0) > 20) then "labels" else empty end),
                  (if ((.content.assignees.totalCount // 0) > 10) then "assignees" else empty end),
                  (if ((.content.subIssues.totalCount // 0) > 20) then "subIssues" else empty end),
                  (if ((.fieldValues.totalCount // 0) > __FIELDPAGE__) then "fields" else empty end)
                ])
  }'

gh_tasks_preflight() {
  local lib
  lib="$(dirname "${BASH_SOURCE[0]}")/require_cmd.sh"
  if [[ -r "$lib" ]]; then
    # shellcheck source=require_cmd.sh
    . "$lib"
  else
    echo "Missing required file: $lib" >&2
    echo "  This plugin install is incomplete; reinstall lunar." >&2
    exit 127
  fi
  # gh only: the --jq filters are gh's own embedded gojq engine, so the
  # standalone jq binary is NOT required. Adding `require_cmd jq` here would
  # refuse hosts where every code path would have worked.
  require_cmd gh "Install the GitHub CLI and authenticate: https://cli.github.com then run 'gh auth login'."
}

# An option's value is whatever argument follows it, so a flag written where a
# value belongs is consumed as that value and lost: `--note --dry-run` sets the
# note to "--dry-run" and leaves the dry run off, turning a preview into a real
# write. The fourth argument is the calling script's own option names, and a
# value matching one of them is refused instead of consumed. Anything else is
# still accepted, so a value that legitimately begins with a dash keeps working
# -- these scripts have no --option=value form to fall back on.
gh_tasks_need_value() {
  local flag="$1" left="$2" value="$3" flags="$4"
  if [[ "$left" -lt 2 ]]; then
    echo "Error: $flag needs a value and nothing followed it." >&2
    echo "  Nothing was applied." >&2
    exit 1
  fi
  local f
  # shellcheck disable=SC2086
  # Split on whitespace deliberately: $flags is a list. Compared one at a time
  # rather than as a substring of the whole, which also matched a value that was
  # a run of consecutive flags -- a note of "--repo --owner" was refused.
  for f in $flags; do
    [[ "$value" == "$f" ]] || continue
    echo "Error: $flag needs a value, but the next argument is $value." >&2
    echo "  Nothing was applied. Give $flag its value, or drop $flag." >&2
    exit 1
  done
}

# How many of a board's fields to read per item. Below GraphQL's 100 cap by
# default so an ordinary board costs less, and raisable because a board wider
# than the page would otherwise show partial field values.
gh_tasks_field_page() {
  local n="${GH_TASKS_FIELD_PAGE:-50}"
  if ! [[ "$n" =~ ^[1-9][0-9]*$ ]] || [[ "$n" -lt 1 ]] || [[ "$n" -gt 100 ]]; then
    echo "Error: GH_TASKS_FIELD_PAGE must be 1-100 with no leading zeros, got: $n" >&2
    exit 1
  fi
  printf '%s' "$n"
}

# GitHub's own status for an issue, separate from any board's Status field. The
# schema marks it as public preview and subject to change, so a reader asks for
# it in one place and can drop it: gh_tasks_expand leaves it out when its second
# argument is "nostatus".
GH_TASKS_ISSUE_STATUS='
                status { name category { key } }'

# The documents carry placeholders rather than literals, because the page size
# appears in a selection AND in the truncation test, and the two disagreeing is
# exactly the bug the test exists to report.
gh_tasks_expand() {
  local doc="$1" page status="$GH_TASKS_ISSUE_STATUS"
  page="$(gh_tasks_field_page)" || exit $?
  [[ "${2:-}" == nostatus ]] && status=""
  doc="${doc//__FIELDPAGE__/$page}"
  doc="${doc//__ISSUESTATUS__/$status}"
  doc="${doc//__ITEMSPAGE__/$GH_TASKS_ITEMS_PAGE}"
  printf '%s' "${doc//__FIELDVALUES__/$GH_TASKS_FIELD_VALUES}"
}

# How many of an issue's board items the resolve reads. Only a full page can
# leave items unread.
GH_TASKS_ITEMS_PAGE=20

# A per-call stderr file, removed once the call returns. The caller's EXIT trap
# removes it too, but only for a call made in the main shell: most calls run
# inside a $( ), where a signal arriving mid-call can leave it behind.
GH_TASKS_ERR=""
gh_tasks_cleanup() {
  [[ -n "$GH_TASKS_ERR" ]] && rm -f "$GH_TASKS_ERR"
  GH_TASKS_ERR=""
}

# Boards need a token scope ordinary `gh` use does not. The scope is not read
# from `gh auth status`: that is human-facing text whose shape is not a
# contract. The API's own refusal is the authority, so a call is attempted and
# its error interpreted.
#
# Two statuses carry meaning. Exit 77 is the scope refusal, which callers must
# propagate rather than treat as "no data" -- an `exit` here ends only the
# command substitution the caller wrapped this in. Return 44 is NOT_FOUND, which
# a caller searching several repositories may skip past; any other non-zero
# means the question could not be asked and must not be read as an answer.
gh_tasks_api() {
  local status=0 out
  GH_TASKS_ERR="$(mktemp "${TMPDIR:-/tmp}/gh-tasks-err.XXXXXX")" || {
    echo "Error: cannot create a temporary file." >&2
    exit 1
  }
  # The status is captured on the command itself: a failed `if cmd; then ...;
  # fi` has its own exit status of 0, so reading $? below one reported success
  # for every failure and handed the caller GitHub's error body as data.
  #
  # Stdout is held back until the status is known, because a GraphQL request that
  # answers with an errors array gets that body printed to stdout -- the --jq
  # filter is not applied to it. A caller reading the result of a failed call
  # therefore received `{"errors":[...]}` as the value, and one that treats a
  # non-empty answer as success carried it onward: a node id of that blob was
  # sent back to GitHub as the item to write fields to.
  out="$(gh api graphql "$@" 2>"$GH_TASKS_ERR")" || status=$?
  if [[ "$status" -eq 0 ]]; then
    printf '%s' "$out"
    gh_tasks_cleanup
    return 0
  fi
  # -E, not a BRE alternation: `\|` is a GNU extension that BSD grep reads as a
  # literal pipe, which would have made this refusal unreachable on macOS.
  if grep -qiE 'read:project|missing required scopes' "$GH_TASKS_ERR"; then
    echo "Missing the 'project' token scope, which boards require." >&2
    echo "  Run: gh auth refresh -s project" >&2
    gh_tasks_cleanup
    exit 77
  fi
  # GitHub answers a missing issue, a missing board and a repository the token
  # cannot see with the same NOT_FOUND, deliberately: an invisible private repo
  # must not be distinguishable from an absent one. Exit 44 separates that whole
  # class from a transport failure, a rate limit or a permission error, because
  # a caller searching several repositories must move on from "not here"
  # without treating "could not ask" the same way.
  if grep -q 'Could not resolve to a' "$GH_TASKS_ERR"; then
    cat "$GH_TASKS_ERR" >&2
    gh_tasks_cleanup
    return 44
  fi
  cat "$GH_TASKS_ERR" >&2
  gh_tasks_cleanup
  return "$status"
}

gh_tasks_detect_repo() {
  gh repo view --json nameWithOwner --jq '.nameWithOwner' 2>/dev/null || {
    echo "Error: not in a GitHub repository, or gh cannot reach it." >&2
    echo "  Run this from a checkout whose remote is on GitHub." >&2
    exit 1
  }
}

gh_tasks_config_path() {
  echo "${GH_TASKS_CONFIG:-$HOME/.claude/gh-tasks.conf}"
}

# Whitespace-separated lines, the shape .agent.env established: a plain keyed
# file needs no JSON parser, and the only one available here would be a new hard
# dependency on jq for a path that exists solely as a fallback.
#
#   <owner/repo>  <board owner>  <board number>  [declared visibility]
#
# Prints "login<TAB>number<TAB>visibility" for a matching remote, nothing if the
# file has no row for it.
gh_tasks_config_lookup() {
  local repo="$1" path line key login num vis want
  path="$(gh_tasks_config_path)"
  [[ -r "$path" ]] || return 0
  # Matched ignoring case, as GitHub treats owner and repository names. The
  # remote reports the canonical spelling, so a row differing only in case is a
  # typo -- and the miss is silent, falling through to a link that a row exists
  # precisely because it cannot be made.
  want="$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')"
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in (\#*|'') continue ;; esac
    # shellcheck disable=SC2086
    set -- $line
    key="${1:-}"; login="${2:-}"; num="${3:-}"; vis="${4:-unspecified}"
    [[ "$(printf '%s' "$key" | tr '[:upper:]' '[:lower:]')" == "$want" ]] || continue
    if [[ -z "$login" || -z "$num" ]]; then
      echo "Error: malformed row for $repo in $path" >&2
      echo "  Expected: <owner/repo> <board owner> <board number> [private|public]" >&2
      exit 1
    fi
    printf '%s\t%s\t%s\n' "$login" "$num" "$vis"
    return 0
  done < "$path"
}

# The keyed file wins over linkage. A row states which board holds this repo's
# tasks and what visibility the workspace expects; linkage only infers the
# board, and cannot carry a declared visibility at all. Query linkage first and
# a row is discarded whenever a board happens to be linked, which nothing
# surfaces: the board that comes back is a real one.
#
# Linkage still covers the common case with no local state, which is the point
# of keeping the queue off any one machine. The file covers what linkage cannot
# express: a board links only to repos under the same owner, so a workspace
# whose board and code repos sit in different orgs has no linkage to read.
#
# Prints "login<TAB>number<TAB>visibility<TAB>source".
gh_tasks_discover() {
  local repo="$1" owner name page linked truncated count cfg

  cfg="$(gh_tasks_config_lookup "$repo")" || exit $?
  if [[ -n "$cfg" ]]; then
    printf '%s\tconfig\n' "$cfg"
    return 0
  fi

  owner="${repo%%/*}"
  name="${repo#*/}"

  page="$(gh_tasks_api \
    -F owner="$owner" -F name="$name" \
    -f query='query($owner: String!, $name: String!) {
      repository(owner: $owner, name: $name) {
        projectsV2(first: 100) {
          totalCount
          nodes { number closed owner { ... on Organization { login } ... on User { login } } }
        }
      }
    }' \
    --jq '(.data.repository.projectsV2) as $p |
          "TRUNCATED\t\((($p.totalCount // 0) > (($p.nodes // []) | length)))",
          (($p.nodes // [])[]
            | select(.closed == false)
            | select(.owner.login != null)
            | "BOARD\t\(.owner.login)\t\(.number)")')" || exit $?

  truncated="$(printf '%s\n' "$page" | awk -F'\t' '$1 == "TRUNCATED" { print $2; exit }')"
  linked="$(printf '%s\n' "$page" | awk -F'\t' '$1 == "BOARD" { print $2 "\t" $3 }')"
  count="$(printf '%s' "$linked" | grep -c . || true)"

  # No count taken from a truncated list is evidence. One open board among those
  # read may not be the only one, and none among them does not mean none exists,
  # so neither the linkage answer below nor the no-board error can be reached
  # from here.
  if [[ "$truncated" == "true" ]]; then
    echo "Error: $repo is linked to more boards than could be read, so linkage cannot" >&2
    echo "  settle which one holds its tasks. Open boards among those read: $count." >&2
    echo "  Name the one to use in $(gh_tasks_config_path):" >&2
    echo "      $repo  <board owner>  <board number>  private" >&2
    exit 1
  fi

  if [[ "$count" -eq 1 ]]; then
    printf '%s\tunspecified\tlinkage\n' "$linked"
    return 0
  fi
  if [[ "$count" -gt 1 ]]; then
    echo "Error: $repo is linked to $count open boards, so which one holds its tasks is ambiguous:" >&2
    printf '%s\n' "$linked" | sed 's/^/        /' >&2
    echo "  Name the one to use in $(gh_tasks_config_path):" >&2
    echo "      $repo  <board owner>  <board number>  private" >&2
    exit 1
  fi

  echo "Error: no task board found for $repo." >&2
  echo "  Link one:   gh project link <number> --owner <owner> --repo $repo" >&2
  echo "  Or name it: $(gh_tasks_config_path)" >&2
  echo "      $repo  <board owner>  <board number>  private" >&2
  exit 1
}

# A NOT_FOUND on the board says nothing about where its number came from, which
# is the one thing needed to fix it: GitHub answers a deleted board, a wrong
# number and a board the token cannot see with the same error.
gh_tasks_board_origin() {
  local source="$1" login="$2" number="$3" repo="${4:-}"
  case "$source" in
    (explicit)
      echo "  Board $number under $login was named by --owner and --number." >&2
      ;;
    (config)
      echo "  Board $number under $login came from a row in $(gh_tasks_config_path):" >&2
      echo "      $repo  $login  $number" >&2
      echo "  Correct that row, or remove it to fall back to the repository's link." >&2
      ;;
    (linkage)
      echo "  Board $number under $login was found through its link to $repo." >&2
      echo "  Re-link the repository, or name a board in $(gh_tasks_config_path)." >&2
      ;;
  esac
}

# Locating an issue's repository is the one thing a single-item read cannot do
# from the issue alone: the caller has a number, and which repo holds it is a
# property of the workspace.
#
# "A repo that has an issue numbered N" is not the same claim as "the repo
# holding board item N" -- only an EXACT line carries the second.
# shellcheck disable=SC2034  # read by gh_tasks_locate_issue below
GH_TASKS_LOCATE_QUERY='query($login: String!, $num: Int!, $first: Int!, $after: String) {
  repositoryOwner(login: $login) {
    ... on ProjectV2Owner {
      projectV2(number: $num) {
        items(first: $first, after: $after) {
          pageInfo { hasNextPage endCursor }
          nodes { content { ... on Issue { number repository { nameWithOwner } } } }
        }
      }
    }
  }
}'

gh_tasks_locate_pages() {
  local n="${GH_TASKS_LOCATE_PAGES:-10}"
  if ! [[ "$n" =~ ^[1-9][0-9]*$ ]] || [[ "$n" -lt 1 ]] || [[ "$n" -gt 100 ]]; then
    echo "Error: GH_TASKS_LOCATE_PAGES must be 1-100 with no leading zeros, got: $n" >&2
    exit 1
  fi
  printf '%s' "$n"
}

# Prints one "EXACT<TAB>owner/name" line per board item matching issue $3, a
# "CANDIDATE<TAB>owner/name" line per distinct repository among the items read,
# and one "MORE<TAB>true|false" line saying whether the board continues past
# them.
gh_tasks_locate_issue() {
  local login="$1" number="$2" issue="$3" page seen="" cursor="" pages=0 cap more=false

  # Every page is read, not just the one holding the first match: whether the
  # board carries this number in more than one repository is a property of the
  # whole board, and a caller told "exact" from a partial read has no way to
  # know it was a guess. The cap bounds the cost of that on a large board and
  # is reported as an incomplete read when it stops the loop.
  cap="$(gh_tasks_locate_pages)" || exit $?
  while :; do
    set -- -F login="$login" -F num="$number" -F first=100 \
           -f query="$GH_TASKS_LOCATE_QUERY"
    [[ -n "$cursor" ]] && set -- "$@" -F after="$cursor"
    page="$(gh_tasks_api "$@" --jq '
      (.data.repositoryOwner.projectV2.items) as $i |
      "NEXT\t\($i.pageInfo.hasNextPage)",
      "CURSOR\t\($i.pageInfo.endCursor // "")",
      (($i.nodes // [])[] | select(.content.number != null)
            | "SEEN\t\(.content.number)\t\(.content.repository.nameWithOwner)")')" || exit $?
    pages=$((pages + 1))
    seen="$seen$(printf '%s\n' "$page" | awk -F'\t' '$1 == "SEEN"')"$'\n'
    if [[ "$(printf '%s\n' "$page" | awk -F'\t' '$1 == "NEXT" { print $2; exit }')" != "true" ]]; then
      break
    fi
    if [[ "$pages" -ge "$cap" ]]; then
      more=true
      break
    fi
    cursor="$(printf '%s\n' "$page" | awk -F'\t' '$1 == "CURSOR" { print $2; exit }')"
    if [[ -z "$cursor" ]]; then
      more=true
      break
    fi
  done

  printf '%s\n' "$seen" | awk -F'\t' -v n="$issue" -v more="$more" '
    $1 == "SEEN" && $2 == n && !exactseen[$3]++ { exact[++e] = $3 }
    $1 == "SEEN" && !seen[$3]++                 { cand[++c] = $3 }
    END {
      for (i = 1; i <= e; i++) print "EXACT\t" exact[i]
      for (i = 1; i <= c; i++) print "CANDIDATE\t" cand[i]
      print "MORE\t" more
    }'
}

# ---------------------------------------------------------------------------
# The write path
# ---------------------------------------------------------------------------
#
# Writes name their repository instead of searching the board for it, which is
# the one place the write path is deliberately less willing than the read path.
# A located repository is a fair answer to "show me task 22" and an unfair
# target for a mutation: two repositories on one board can both hold an issue
# numbered 22, and the write cannot be taken back.

# Every ID a write needs arrives in one call: the board's ID, each field's ID
# with the IDs of the values it can take, the repository's ID and real
# visibility, and -- for an existing task -- the issue's ID with its item ID on
# this board. Resolving twice would mean two snapshots, and a field renamed
# between them leaves a mutation carrying an ID that the name no longer means.
#
# The board is never paged to find the item. An issue carries its own
# projectItems, so the item ID comes from the issue for the cost of a selection
# rather than a walk over every item on the board.
#
# @include keeps one document for both shapes rather than two that drift. The
# issue selection is skipped on a create, where no issue exists to name.
# shellcheck disable=SC2034  # read by the gh_tasks_* scripts that source this
GH_TASKS_RESOLVE_QUERY='query($login: String!, $num: Int!, $owner: String!, $name: String!, $issue: Int!, $withIssue: Boolean!) {
  repositoryOwner(login: $login) {
    ... on ProjectV2Owner {
      projectV2(number: $num) {
        id
        number
        title
        url
        public
        fields(first: __FIELDPAGE__) {
          totalCount
          nodes {
            ... on ProjectV2FieldCommon { id name dataType }
            ... on ProjectV2SingleSelectField { options { id name } }
            ... on ProjectV2IterationField {
              configuration { iterations { id title } }
            }
          }
        }
      }
    }
  }
  repository(owner: $owner, name: $name) {
    id
    nameWithOwner
    visibility
    hasIssuesEnabled
    labels(first: 100) { totalCount nodes { id name } }
    issue(number: $issue) @include(if: $withIssue) {
      id
      number
      title
      state
      url
      parent { number }
      projectItems(first: __ITEMSPAGE__) {
        totalCount
        nodes {
          id
          project {
            id
            number
            public
            owner { ... on Organization { login } ... on User { login } }
          }
        }
      }
    }
  }
}'

# Free text goes LAST on every tagged line. A board's field names and option
# names come from whoever made the board, so a name holding a tab shifts no
# column that is read by position. A line break in a name is replaced with
# U+FFFD, here and on every tagged line in these scripts: left in, it would
# start a line of its own that could pose as any tag, REPOVIS included, and be
# read ahead of the real one.
GH_TASKS_RESOLVE_JQ='
  (.data.repositoryOwner.projectV2) as $p |
  (.data.repository) as $r |
  "PROJECT\t\($p.id // "")",
  "BOARDNUM\t\($p.number // 0)",
  "FIELDSTOTAL\t\($p.fields.totalCount // 0)",
  "BOARDTITLE\t\($p.title | tojson)",
  "BOARDURL\t\($p.url | tojson)",
  "BOARDPUBLIC\t\($p.public // false)",
  (($p.fields.nodes // [])[] | select(.name != null) | . as $f |
    "FIELD\t\($f.dataType)\t\($f.id)\t\($f.name | gsub("[\r\n]"; "\ufffd"))",
    (($f.options // [])[] | "OPTION\t\($f.id)\t\(.id)\t\(.name | gsub("[\r\n]"; "\ufffd"))"),
    (($f.configuration.iterations // [])[] | "OPTION\t\($f.id)\t\(.id)\t\(.title | gsub("[\r\n]"; "\ufffd"))")),
  "REPOID\t\($r.id // "")",
  "REPOVIS\t\($r.visibility // "")",
  "REPOISSUES\t\($r.hasIssuesEnabled // false)",
  "LABELSTOTAL\t\($r.labels.totalCount // 0)",
  (($r.labels.nodes // [])[] | "LABEL\t\(.id)\t\(.name | gsub("[\r\n]"; "\ufffd"))"),
  (if $r.issue == null then empty else
    "ISSUEID\t\($r.issue.id)",
    "ISSUESTATE\t\($r.issue.state)",
    "ISSUEPARENT\t\($r.issue.parent.number // "")",
    "ITEMSTOTAL\t\($r.issue.projectItems.totalCount // 0)",
    "ISSUEURL\t\($r.issue.url | tojson)",
    "ISSUETITLE\t\($r.issue.title | tojson)",
    (($r.issue.projectItems.nodes // [])[]
      | select(.project.id == ($p.id // "")) | "ITEM\t\(.id)"),
    (($r.issue.projectItems.nodes // [])[] | .project
      | "BOARDITEM\t\(.id)\t\(.public // false)\t\(.number)\t\(.owner.login // "")")
  end)'

# A GraphQL String! variable is passed with -f, never -F: -F parses what looks
# like a number or a boolean into one, so a login or a title of "123" would
# arrive as an Int and the query would be rejected on its type.
gh_tasks_resolve() {
  local login="$1" number="$2" repo="$3" issue="${4:-}" with=false doc
  local owner="${repo%%/*}" name="${repo#*/}"
  [[ -n "$issue" ]] && with=true
  doc="$(gh_tasks_expand "$GH_TASKS_RESOLVE_QUERY")" || exit $?
  gh_tasks_api \
    -f login="$login" -F num="$number" \
    -f owner="$owner" -f name="$name" \
    -F issue="${issue:-0}" -F withIssue="$with" \
    -f query="$doc" --jq "$GH_TASKS_RESOLVE_JQ"
}

gh_tasks_resolved() {
  printf '%s\n' "$1" | awk -F'\t' -v tag="$2" '
    $1 == tag { v = $2; for (i = 3; i <= NF; i++) v = v "\t" $i; print v; exit }'
}

# Names are matched against the board's own answer and mutations carry only the
# IDs it gave: an ID GitHub does not know is an error, where a misspelled name
# would be a write that quietly lands on nothing.
#
# Case folding is a fallback, not the match, and an ambiguous name refuses
# rather than picking -- a board may hold both `Status` and `status`, and
# neither is the obvious one.
#
# Prints "id<TAB>dataType<TAB>name", the name as the board spells it: a caller
# reporting back what the user typed would name a field the board does not have,
# and `area` matching `Area` is the whole point of folding the case.
gh_tasks_field_id() {
  local resolved="$1" want="$2" hit
  # ENVIRON, not -v: awk reads backslash escapes in a -v value, which would
  # change a name holding a backslash before it was compared. The "" keeps it
  # text, since awk compares two number-like strings as numbers: 1.1 == 1.10.
  hit="$(printf '%s\n' "$resolved" | GH_TASKS_WANT="$want" awk -F'\t' '
    BEGIN { want = ENVIRON["GH_TASKS_WANT"] "" }
    $1 == "FIELD" {
      name = $4; for (i = 5; i <= NF; i++) name = name "\t" $i
      if (name == want)                    { exact[++e] = $3 "\t" $2 "\t" name }
      else if (tolower(name) == tolower(want)) { fold[++f] = $3 "\t" $2 "\t" name }
    }
    END {
      if (e == 1) { print exact[1]; exit }
      if (e > 1)  { print "AMBIGUOUS"; exit }
      if (f == 1) { print fold[1]; exit }
      if (f > 1)  { print "AMBIGUOUS"; exit }
    }')"
  if [[ "$hit" == "AMBIGUOUS" ]]; then
    echo "Error: more than one field on this board is named '$want'." >&2
    echo "  Spell the one you mean exactly as the board does." >&2
    exit 1
  fi
  if [[ -z "$hit" ]]; then
    echo "Error: this board has no field named '$want'. It has:" >&2
    gh_tasks_field_list "$resolved" >&2
    exit 1
  fi
  printf '%s' "$hit"
}

gh_tasks_field_list() {
  printf '%s\n' "$1" | awk -F'\t' '
    $1 == "FIELD" {
      name = $4; for (i = 5; i <= NF; i++) name = name "\t" $i
      printf "      %s [%s]\n", name, $2
    }'
}

# Prints "id<TAB>name" for the named value of a select or iteration field, the
# name as the board spells it. Exits 2 when no value matches, so a caller can
# tell that from a tie, and 1 for a tie.
gh_tasks_option_id() {
  local resolved="$1" field="$2" want="$3" label="$4" hit
  # ENVIRON, not -v: awk reads backslash escapes in a -v value, which would
  # change a name holding a backslash before it was compared. The "" keeps it
  # text, since awk compares two number-like strings as numbers: 1.1 == 1.10.
  hit="$(printf '%s\n' "$resolved" | GH_TASKS_WANT="$want" awk -F'\t' -v fid="$field" '
    BEGIN { want = ENVIRON["GH_TASKS_WANT"] "" }
    $1 == "OPTION" && $2 == fid {
      name = $4; for (i = 5; i <= NF; i++) name = name "\t" $i
      if (name == want)                        { exact[++e] = $3 "\t" name }
      else if (tolower(name) == tolower(want)) { fold[++f] = $3 "\t" name }
    }
    END {
      if (e == 1) { print exact[1]; exit }
      if (e > 1)  { print "AMBIGUOUS"; exit }
      if (f == 1) { print fold[1]; exit }
      if (f > 1)  { print "AMBIGUOUS"; exit }
    }')"
  if [[ "$hit" == "AMBIGUOUS" ]]; then
    echo "Error: field '$label' has more than one value named '$want'." >&2
    exit 1
  fi
  if [[ -z "$hit" ]]; then
    echo "Error: field '$label' has no value named '$want'. It accepts:" >&2
    printf '%s\n' "$resolved" | awk -F'\t' -v fid="$field" '
      $1 == "OPTION" && $2 == fid {
        name = $4; for (i = 5; i <= NF; i++) name = name "\t" $i
        printf "      %s\n", name
      }' >&2
    exit 2
  fi
  printf '%s' "$hit"
}

# The page of labels the resolve read is searched first because it is what
# matches a name whose case differs from the repository's. GitHub's
# label(name:) is case-sensitive, so it can only answer for an exact spelling --
# but it is not bounded by that page, which is what a repository holding more
# labels than were read needs.
#
# The repository's own spelling is returned beside the id: matching ignoring
# case means the name asked for and the label applied can differ, and a report
# that echoes the request cannot show that.
gh_tasks_label_id() {
  local resolved="$1" want="$2" repo="$3" hit total read_n status=0
  # ENVIRON, not -v: awk reads backslash escapes in a -v value, which would
  # change a name holding a backslash before it was compared. The "" keeps it
  # text, since awk compares two number-like strings as numbers: 1.1 == 1.10.
  hit="$(printf '%s\n' "$resolved" | GH_TASKS_WANT="$want" awk -F'\t' '
    BEGIN { want = ENVIRON["GH_TASKS_WANT"] "" }
    $1 == "LABEL" {
      name = $3; for (i = 4; i <= NF; i++) name = name "\t" $i
      if (name == want)                        { exact = $2 "\t" name; exit }
      else if (tolower(name) == tolower(want)) { fold = $2 "\t" name }
    }
    END { if (exact != "") print exact; else if (fold != "") print fold }')"
  if [[ -z "$hit" ]]; then
    hit="$(gh_tasks_api -f owner="${repo%%/*}" -f name="${repo#*/}" -f label="$want" \
      -f query='query($owner: String!, $name: String!, $label: String!) {
        repository(owner: $owner, name: $name) { label(name: $label) { id name } }
      }' --jq '.data.repository.label | select(. != null) | "\(.id)\t\(.name | gsub("[\r\n]"; "\ufffd"))"')" || status=$?
    [[ "$status" -eq 0 ]] || exit "$status"
  fi
  if [[ -z "$hit" ]]; then
    total="$(gh_tasks_resolved "$resolved" LABELSTOTAL)"
    read_n="$(printf '%s\n' "$resolved" | awk -F'\t' '$1 == "LABEL" { n++ } END { print n + 0 }')"
    if [[ "${total:-0}" -gt "$read_n" ]]; then
      echo "Error: $repo has no label spelled exactly '$want'." >&2
      echo "  $read_n of its $total labels were read, and none of those matches" >&2
      echo "  ignoring case either. One beyond them is found only by its exact" >&2
      echo "  spelling, so check the case and name it as the repository has it." >&2
    else
      echo "Error: $want is not a label on this repository, among the $total read." >&2
      echo "  Create it first, or name one that exists." >&2
    fi
    exit 1
  fi
  printf '%s' "$hit"
}

# Read only when --milestone is given. The server filters on the title, ignoring
# case and matching substrings, so every exact and case-folded candidate comes
# back and gh_tasks_milestone_pick chooses among them. CURRENT carries the
# issue's milestone, empty when it has none.
GH_TASKS_MILESTONE_QUERY='query($owner: String!, $name: String!, $num: Int!, $q: String!) {
  repository(owner: $owner, name: $name) {
    issue(number: $num) { milestone { title } }
    milestones(first: 100, query: $q, states: [OPEN, CLOSED]) {
      totalCount
      nodes { id state title }
    }
  }
}'
GH_TASKS_MILESTONE_JQ='
  (.data.repository) as $r |
  "CURRENT\t\($r.issue.milestone.title // "" | gsub("[\r\n]"; "\ufffd"))",
  "MILESTONESTOTAL\t\($r.milestones.totalCount // 0)",
  (($r.milestones.nodes // [])[] | "MILESTONE\t\(.id)\t\(.state)\t\(.title | gsub("[\r\n]"; "\ufffd"))")'

# Prints the tagged lines above for issue $2 in repository $1, with candidates
# for the title $3. Returns gh_tasks_api's status.
gh_tasks_milestone_lookup() {
  local repo="$1" issue="$2" want="$3"
  gh_tasks_api -f owner="${repo%%/*}" -f name="${repo#*/}" -F num="$issue" \
    -f q="$want" -f query="$GH_TASKS_MILESTONE_QUERY" --jq "$GH_TASKS_MILESTONE_JQ"
}

# Finds the name $5 among the lines of $1 tagged $2, whose name runs from
# column $4 to the end, exactly first and then ignoring case. GitHub allows two
# names that differ only in case, so more than one candidate at the level that
# matched is a tie rather than a choice. The line tagged $3 says how many exist,
# so a case-folded match is not trusted when some went unread. Prints one of:
# HIT and the matched line's columns from 2 on, AMBIG and a name per candidate,
# UNREAD with the counts, or NONE.
gh_tasks_name_match() {
  # ENVIRON, not -v: awk reads backslash escapes in a -v value, which would
  # change a name holding a backslash before it was compared. The "" keeps it
  # text, since awk compares two number-like strings as numbers: 1.1 == 1.10.
  printf '%s\n' "$1" | GH_TASKS_WANT="$5" awk -F'\t' -v tag="$2" -v ttag="$3" -v col="$4" '
    BEGIN { want = ENVIRON["GH_TASKS_WANT"] ""; col += 0 }
    $1 == ttag { total = $2 + 0 }
    $1 == tag {
      t = $col; for (i = col + 1; i <= NF; i++) t = t "\t" $i
      row = $2; for (i = 3; i <= NF; i++) row = row "\t" $i
      read_n++
      if (t == want) { ne++; exact = row; et[ne] = t }
      else if (tolower(t) == tolower(want)) { nf++; fold = row; ft[nf] = t }
    }
    END {
      if (ne == 1) { print "HIT\t" exact; exit }
      if (ne > 1)  { for (i = 1; i <= ne; i++) print "AMBIG\t" et[i]; exit }
      if (total > read_n) { print "UNREAD\t" read_n "\t" total; exit }
      if (nf == 1) { print "HIT\t" fold; exit }
      if (nf > 1)  { for (i = 1; i <= nf; i++) print "AMBIG\t" ft[i]; exit }
      print "NONE"
    }'
}

# Picks the milestone titled $2 from the MILESTONE lines in $1 and prints
# "id<TAB>state<TAB>title". Returns 2 when nothing matched, so the caller can
# list what does exist, and 1 for every other refusal.
gh_tasks_milestone_pick() {
  local lines="$1" want="$2" repo="$3" out kind
  out="$(gh_tasks_name_match "$lines" MILESTONE MILESTONESTOTAL 4 "$want")"
  kind="${out%%$'\t'*}"
  case "$kind" in
    (HIT) printf '%s' "${out#HIT$'\t'}"; return 0 ;;
    (AMBIG)
      echo "Error: more than one milestone on $repo is titled '$want':" >&2
      printf '%s\n' "$out" | awk '{ sub(/^AMBIG\t/, "    "); print }' >&2
      echo "  Name it with the exact case it has." >&2 ;;
    (UNREAD)
      echo "Error: too many milestones on $repo contain '$want' to read them all," >&2
      echo "  and none of those read is titled exactly that. Name it exactly." >&2 ;;
    (*)
      echo "Error: $repo has no milestone titled '$want'." >&2
      return 2 ;;
  esac
  return 1
}

# The repository's issue statuses and the issue's own, as tagged lines. Only a
# run that sets a status reads them: the schema marks them as public preview,
# and a run that does not need them should not fail when they change. A
# category's state says whether the status closes the issue, which holds for a
# category GitHub adds later as well as for the ones it has now, and its
# stateReason is the reason that close records. A status with no reason reads
# "-", since `read` with a tab IFS drops an empty column and shifts the name.
GH_TASKS_STATUS_QUERY='query($owner: String!, $name: String!, $num: Int!) {
  repository(owner: $owner, name: $name) {
    planningStatuses(first: 100) {
      totalCount
      nodes { id name category { state stateReason } }
    }
    issue(number: $num) { state status { id name } viewerCanSetStatus }
  }
}'
GH_TASKS_STATUS_JQ='
  (.data.repository) as $r |
  "ISSUESTATE\t\($r.issue.state // "")",
  "CURRENTID\t\($r.issue.status.id // "")",
  "CURRENT\t\($r.issue.status.name // "" | gsub("[\r\n]"; "\ufffd"))",
  "CANSET\t\($r.issue.viewerCanSetStatus // false)",
  "STATUSESTOTAL\t\($r.planningStatuses.totalCount // 0)",
  (($r.planningStatuses.nodes // [])[]
    | "STATUS\t\(.id)\t\(.category.state)\t\(.category.stateReason // "-")\t\(.name | gsub("[\r\n]"; "\ufffd"))")'

# Prints the tagged lines above for issue $2 in repository $1. Returns
# gh_tasks_api's status.
gh_tasks_status_lookup() {
  gh_tasks_api -f owner="${1%%/*}" -f name="${1#*/}" -F num="$2" \
    -f query="$GH_TASKS_STATUS_QUERY" --jq "$GH_TASKS_STATUS_JQ"
}

# Picks the status named $2 from the STATUS lines in $1 and prints
# "id<TAB>state<TAB>reason<TAB>name", where state is OPEN for a status that
# keeps the issue open and reason is the stateReason a closing one records.
# Every refusal returns 1, and one for a name matching nothing lists the
# repository's statuses.
gh_tasks_status_pick() {
  local lines="$1" want="$2" repo="$3" out kind
  out="$(gh_tasks_name_match "$lines" STATUS STATUSESTOTAL 5 "$want")"
  kind="${out%%$'\t'*}"
  case "$kind" in
    (HIT) printf '%s' "${out#HIT$'\t'}"; return 0 ;;
    (AMBIG)
      echo "Error: more than one issue status on $repo is named '$want':" >&2
      printf '%s\n' "$out" | awk '{ sub(/^AMBIG\t/, "    "); print }' >&2
      echo "  Name it with the exact case it has." >&2 ;;
    (UNREAD)
      echo "Error: $repo has more issue statuses than were read, and none of those" >&2
      echo "  read is named exactly '$want'. Name it exactly." >&2 ;;
    (*)
      if ! printf '%s\n' "$lines" | awk -F'\t' '$1 == "STATUS" { found = 1 } END { exit !found }'; then
        echo "Error: GitHub returned no issue statuses for $repo, so there is none to set." >&2
        return 1
      fi
      echo "Error: $repo has no issue status named '$want'. Its statuses:" >&2
      printf '%s\n' "$lines" | awk -F'\t' '$1 == "STATUS" {
        t = $5; for (i = 6; i <= NF; i++) t = t "\t" $i
        print "    " t ($3 == "CLOSED" ? " (closes the issue)" : "") }' >&2 ;;
  esac
  return 1
}

# ProjectV2CustomFieldType -- GitHub's own enum of the field types a project
# defines, which is exactly the set `updateProjectV2ItemFieldValue` accepts. Every
# other dataType on a board is a view of the issue (its labels, its assignees,
# its milestone, its title), writable only on the issue itself.
gh_tasks_field_writable() {
  case "$2" in
    (TEXT|NUMBER|DATE|SINGLE_SELECT|MULTI_SELECT|ITERATION) return 0 ;;
  esac
  echo "Error: '$1' is a $2 field, which the board does not store." >&2
  case "$2" in
    (TITLE)     echo "  It shows the issue's title; change it with gh_tasks_update.sh --title." >&2 ;;
    (LABELS)    echo "  It shows the issue's labels; change them on the issue." >&2 ;;
    (ASSIGNEES) echo "  It shows the issue's assignees; change them on the issue." >&2 ;;
    (MILESTONE) echo "  It shows the issue's milestone; set it with gh_tasks_update.sh --milestone." >&2 ;;
    (*)         echo "  It is derived from the issue and cannot be set." >&2 ;;
  esac
  exit 1
}

# The guard is about publishing, not about configuration. A board found by
# linkage carries no declaration at all, which is the common case and the point
# of the design, so a write into a private repository proceeds and only a write
# that would be world-visible needs the caller to have said so out loud.
#
# A declaration, where one exists, is held to exactly. A workspace that says
# private over a repository that is not is a disagreement that only the person
# who wrote the row can settle, so these scripts refuse instead of choosing.
gh_tasks_visibility_guard() {
  local declared="$1" actual="$2" repo="$3" ok="$4"
  case "$declared" in
    (private|public)
      if [[ "$actual" != "$(printf '%s' "$declared" | tr '[:lower:]' '[:upper:]')" ]]; then
        echo "Refusing to write: $(gh_tasks_config_path) declares $declared for $repo," >&2
        echo "  but GitHub reports it $actual. Correct the row, or the repository." >&2
        exit 78
      fi
      ;;
  esac
  if [[ "$actual" == "PUBLIC" && "$ok" != "1" ]]; then
    echo "Refusing to write: $repo is PUBLIC, so this would be world-readable." >&2
    echo "  Pass --public-ok to write to it anyway." >&2
    exit 78
  fi
}

# Decides a write by what it would make readable. A board field's value is as
# visible as the board, whatever the issue's repository; anything written to the
# issue is as visible as the repository. $5 and $6 are 1 when the write touches
# the issue or the board's fields, and $8 names the board in a refusal. $9, when
# given, is printed ahead of either visibility refusal: it names what makes the
# write reach a public place, such as a workflow that closes the issue or sets
# a board's Status, which a refusal would otherwise hide.
gh_tasks_write_guard() {
  local declared="$1" vis="$2" repo="$3" board_public="$4"
  local issue_write="$5" field_write="$6" ok="$7" board="$8" cause="${9:-}" repo_ok=1 mismatch=0
  [[ "$issue_write" == 1 ]] && repo_ok="$ok"
  # A declaration that disagrees with GitHub refuses for that reason first, and
  # the line would sit over the wrong refusal.
  case "$declared" in
    (private|public)
      [[ "$vis" == "$(printf '%s' "$declared" | tr '[:lower:]' '[:upper:]')" ]] || mismatch=1 ;;
  esac
  if [[ -n "$cause" && "$mismatch" -eq 0 && "$ok" != 1 ]] \
     && { [[ "$issue_write" == 1 && "$vis" == PUBLIC ]] \
          || [[ "$field_write" == 1 && "$board_public" == true ]]; }; then
    echo "$cause" >&2
  fi
  gh_tasks_visibility_guard "$declared" "$vis" "$repo" "$repo_ok"
  if [[ "$field_write" == 1 && "$board_public" == true && "$ok" != 1 ]]; then
    echo "Refusing to write: $board is PUBLIC, so its field values are world-readable." >&2
    echo "  Pass --public-ok to write to it anyway." >&2
    exit 78
  fi
}

# Prints true when board $2 under $1 has the built-in workflow named $3 on,
# false only when it is listed and off, unknown otherwise, and unreadable when
# the workflows could not be read at all. The API says whether a workflow is on
# but not which value it watches or sets.
gh_tasks_board_workflow() {
  local out="" status=0
  out="$(gh_tasks_api -f login="$1" -F num="$2" \
    -f query='query($login: String!, $num: Int!) {
      repositoryOwner(login: $login) {
        ... on ProjectV2Owner {
          projectV2(number: $num) { workflows(first: 50) { nodes { name enabled } } }
        }
      }
    }' --jq '(.data.repositoryOwner.projectV2.workflows.nodes // [])[]
      | "WORKFLOW\t\(.enabled)\t\(.name | gsub("[\r\n]"; "\ufffd"))"' 2>/dev/null)" || status=$?
  if [[ "$status" -ne 0 ]]; then printf 'unreadable'; return 0; fi
  gh_tasks_workflow_pick "$out" "$3"
}

# "Auto-close issue" closes an issue when its Status reaches the done value the
# board names.
gh_tasks_board_autocloses() {
  gh_tasks_board_workflow "$1" "$2" "auto-close issue"
}

# Decides from the WORKFLOW lines in $1 whether the workflow named $2 is on,
# matching the name case-insensitively. A missing entry can be a failed read, a
# list cut short, or a token shown no workflows, so it never counts as off.
gh_tasks_workflow_pick() {
  printf '%s\n' "$1" | awk -F'\t' -v want="$2" '
    $1 == "WORKFLOW" {
      name = $3; for (i = 4; i <= NF; i++) name = name "\t" $i
      if (tolower(name) == tolower(want)) { seen = 1; if ($2 == "true") on = 1 }
    }
    END { print (on ? "true" : (seen ? "false" : "unknown")) }'
}

# Prints CLOSED once issue $2 in repository $1 reads as closed, checking up to
# five times a second apart, or else what the last check read: OPEN, or nothing
# when it failed. A board workflow closes an issue about a second after the
# write that triggers it, and nothing in that write's answer says so.
gh_tasks_await_close() {
  local now="" _
  for _ in 1 2 3 4 5; do
    sleep 1
    now="$(gh_tasks_api -f owner="${1%%/*}" -f name="${1#*/}" -F num="$2" \
      -f query='query($owner: String!, $name: String!, $num: Int!) {
        repository(owner: $owner, name: $name) { issue(number: $num) { state } }
      }' --jq '.data.repository.issue.state // ""' 2>/dev/null)" || now=""
    [[ "$now" == CLOSED ]] && break
  done
  printf '%s' "$now"
}

# Prints 1 when a write counts as writing to the issue: $1 is 1 for a write
# that does so directly, $2 is 1 when it sets the Status field, $3 is what
# gh_tasks_board_autocloses said, and $4 is the issue's state. Setting Status on
# a board that may close an open issue counts, since a close is as public as the
# issue.
gh_tasks_issue_write() {
  if [[ "$1" == 1 ]] || { [[ "$2" == 1 && "$3" != false && "$4" == OPEN ]]; }; then
    echo 1
  else
    echo 0
  fi
}

# Escapes a string for JSON output. Only the write path needs it: the readers
# echo back nothing but what the API gave them, already serialised by gh's own
# jq, while a write reports names and values that came from the command line.
#
# The control characters left after the named five have no JSON escape short of
# \u, and none of them belongs in a field name or a task title, so they are
# dropped rather than smuggled into output that then fails to parse.
gh_tasks_json_string() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  printf '"%s"' "$(printf '%s' "$s" | tr -d '\000-\010\013\014\016-\037')"
}

# One resolve asks for a repository, a board and an issue together, and one
# NOT_FOUND cannot say which of the three was missing -- while the three have
# different fixes: a wrong repository or issue number is the caller's to
# correct, a board that cannot be read is the configuration's.
#
# Each half is asked for on its own rather than the error message parsed. That
# costs up to two more queries, on a path that has already failed, and does not
# rest on the wording of a message that is not a contract.
#
# Prints "repo", "board" or "issue".
gh_tasks_resolve_blame() {
  local login="$1" number="$2" repo="$3" status=0
  gh_tasks_api -f owner="${repo%%/*}" -f name="${repo#*/}" \
    -f query='query($owner: String!, $name: String!) {
      repository(owner: $owner, name: $name) { id }
    }' --jq '.data.repository.id' >/dev/null 2>&1 || status=$?
  if [[ "$status" -ne 0 ]]; then printf 'repo'; return 0; fi
  status=0
  gh_tasks_resolve "$login" "$number" "$repo" >/dev/null 2>&1 || status=$?
  if [[ "$status" -ne 0 ]]; then printf 'board'; else printf 'issue'; fi
}

# A field's value, validated and turned into whatever the mutation must carry:
# an option's ID for a select, the value itself for the rest.
#
# Set as globals rather than printed, because a TEXT value is arbitrary text. A
# value holding a tab or a newline cannot be read back out of one string, and
# both the ID the mutation carries and the spelling to report are needed.
#
# Resolving a value here rather than at the mutation is what lets a create
# validate every field before it makes anything: a misspelled option must not
# leave a task behind.
GH_TASKS_VALUE_ID=""
GH_TASKS_VALUE_SHOWN=""

# True when YYYY-MM-DD $1 names a day on the calendar. The shape alone lets
# 2026-06-31 through, to fail at GitHub after earlier writes have landed.
gh_tasks_real_date() {
  local y=$((10#${1:0:4})) m=$((10#${1:5:2})) d=$((10#${1:8:2})) last=31
  case "$m" in
    (4|6|9|11) last=30 ;;
    (2) last=28
        if (( y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) )); then last=29; fi ;;
  esac
  (( m >= 1 && m <= 12 && d >= 1 && d <= last ))
}

# Prints $1 as one shell word: in single quotes, with each single quote inside
# closed, given in double quotes, and reopened.
gh_tasks_shell_quote() {
  local sq="'" esc="'\"'\"'"
  printf "'%s'" "${1//$sq/$esc}"
}

# Prints why $1 cannot be an option name -- blank, lines, control or edges -- or
# nothing when it can.
gh_tasks_option_name_fault() {
  local v="$1"
  if [[ -z "${v//[[:space:]]/}" ]]; then printf blank
  elif [[ "$v" == *$'\n'* || "$v" == *$'\r'* ]]; then printf lines
  elif [[ "$(printf '%s.' "$v" | tr -d '\001-\037\177')" != "$v." ]]; then printf control
  elif [[ "$v" =~ ^[[:space:]] || "$v" =~ [[:space:]]$ ]]; then printf edges
  fi
}

# Prints the gh_tasks_field.sh command that adds value $2 to field $1 on the
# board a refused command used: found for repository $3, or named as owner $4
# and board $5 when discovery source $6 says it was named. A discovered board is
# left to discovery, which repeats from the same repository and keeps the
# declared-visibility check that naming the board skips.
gh_tasks_option_hint() {
  local cmd w flagish='^-(h|-[A-Za-z][A-Za-z-]*)$'
  # gh_tasks_field.sh reads -h and --help anywhere as a request for help, and its
  # own flags as flags, so a word shaped like either would not be added.
  for w in "$1" "$2"; do
    if [[ "$w" =~ $flagish ]]; then return 0; fi
  done
  cmd="gh_tasks_field.sh --field $(gh_tasks_shell_quote "$1") --add-option $(gh_tasks_shell_quote "$2")"
  if [[ -n "$3" ]]; then cmd="$cmd --repo $(gh_tasks_shell_quote "$3")"; fi
  if [[ "$6" == explicit && -n "$4" ]]; then
    cmd="$cmd --owner $(gh_tasks_shell_quote "$4") --number $(gh_tasks_shell_quote "$5")"
  fi
  echo "  To add it as a new value: $cmd" >&2
}

# Settles value $5 for field $2, of type $3 and named $4, from resolve output $1.
# $6 to $9 -- repository, owner, board number and discovery source -- only aim
# the hint that names gh_tasks_field.sh.
gh_tasks_field_value() {
  local resolved="$1" fid="$2" kind="$3" name="$4" raw="$5" found status=0
  GH_TASKS_VALUE_ID="$raw"
  GH_TASKS_VALUE_SHOWN="$raw"
  case "$kind" in
    (TEXT) ;;
    (NUMBER)
      if ! [[ "$raw" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then
        echo "Error: field '$name' takes a number; got: $raw" >&2
        exit 1
      fi ;;
    (DATE)
      if ! [[ "$raw" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || ! gh_tasks_real_date "$raw"; then
        echo "Error: field '$name' takes a date as YYYY-MM-DD; got: $raw" >&2
        exit 1
      fi ;;
    (SINGLE_SELECT|ITERATION)
      found="$(gh_tasks_option_id "$resolved" "$fid" "$raw" "$name")" || status=$?
      if [[ "$status" -ne 0 ]]; then
        if [[ "$status" -eq 2 && "$kind" == SINGLE_SELECT && -z "$(gh_tasks_option_name_fault "$raw")" ]]; then
          gh_tasks_option_hint "$name" "$raw" "${6:-}" "${7:-}" "${8:-}" "${9:-}"
        fi
        exit 1
      fi
      # shellcheck disable=SC2034  # both are read by the scripts that source this
      IFS=$'\t' read -r GH_TASKS_VALUE_ID GH_TASKS_VALUE_SHOWN <<<"$found" ;;
    (MULTI_SELECT)
      echo "Error: field '$name' takes more than one value, which these scripts do not write yet." >&2
      exit 1 ;;
    (*) gh_tasks_field_writable "$name" "$kind" ;;
  esac
}

# The field's type picks the document, so the mutation is never built around the
# value: it arrives as a typed variable, where interpolating it would hand
# whoever can name a board field a way to rewrite the mutation.
#
# A select's option ID is eight hex characters, so an ID of "12345678" is
# ordinary. Only the Float goes through -F: everything else is a String! or a
# Date!, and -F would send a numeric-looking one as a number and have the write
# rejected on its type.
gh_tasks_field_write() {
  local project="$1" item="$2" fid="$3" kind="$4" value="$5" doc var vopt=-f
  case "$kind" in
    (TEXT)          doc='value: {text: $v}';                 var='$v: String!' ;;
    (NUMBER)        doc='value: {number: $v}';               var='$v: Float!'; vopt=-F ;;
    (DATE)          doc='value: {date: $v}';                 var='$v: Date!' ;;
    (SINGLE_SELECT) doc='value: {singleSelectOptionId: $v}'; var='$v: String!' ;;
    (ITERATION)     doc='value: {iterationId: $v}';          var='$v: String!' ;;
    (*) echo "Error: a $kind field cannot be written." >&2; return 1 ;;
  esac
  gh_tasks_api -f p="$project" -f i="$item" -f f="$fid" "$vopt" v="$value" \
    -f query="mutation(\$p: ID!, \$i: ID!, \$f: ID!, $var) {
      updateProjectV2ItemFieldValue(input: {projectId: \$p, itemId: \$i, fieldId: \$f, $doc}) {
        projectV2Item { id }
      }
    }" --jq '.data.updateProjectV2ItemFieldValue.projectV2Item.id'
}

# ---------------------------------------------------------------------------
# A single-select field's options
# ---------------------------------------------------------------------------
#
# updateProjectV2Field replaces a field's whole option list. An option sent back
# with its id keeps its identity, and the items holding it keep their value; an
# option left out is deleted, and every item holding it loses that value. So the
# options are read with every input field the mutation takes and sent back as
# GitHub serialised them, never rebuilt from their names.
GH_TASKS_OPTIONS_SELECTION='... on ProjectV2SingleSelectField { id options { id name color description } }'

# For the field bound to $n: FIELDNODE, empty when there is no such field, then
# per option an OPTION line in the resolve's shape, free text last, and an
# OPTJSON line holding the option's id and the option as one JSON object. gh's
# jq sorts an object's keys, so the id is a column of its own rather than found
# inside the JSON.
GH_TASKS_OPTIONS_JQ='
  "FIELDNODE\t\($n.id // "")",
  (($n.options // [])[] |
    "OPTION\t\($n.id)\t\(.id)\t\(.name | gsub("[\r\n]"; "\ufffd"))",
    "OPTJSON\t\($n.id)\t\(.id)\t\({id, name, color, description} | tojson)")'

# shellcheck disable=SC2034  # read by gh_tasks_field.sh
GH_TASKS_ADD_OPTION_MUTATION="mutation(\$f: ID!, \$o: [ProjectV2SingleSelectFieldOptionInput!]!) {
  updateProjectV2Field(input: {fieldId: \$f, singleSelectOptions: \$o}) {
    projectV2Field { $GH_TASKS_OPTIONS_SELECTION }
  }
}"

gh_tasks_field_options() {
  gh_tasks_api -f f="$1" \
    -f query="query(\$f: ID!) { node(id: \$f) { $GH_TASKS_OPTIONS_SELECTION } }" \
    --jq "(.data.node) as \$n | $GH_TASKS_OPTIONS_JQ"
}

# Prints the spelling of the option on field $2 that is named $3 ignoring case,
# from the OPTION lines in $1, and returns 1 when there is none.
gh_tasks_option_taken() {
  local hit
  # ENVIRON, not -v, and compared after tolower(), which returns text: a name
  # holding a backslash or shaped like a number matches only itself.
  hit="$(printf '%s\n' "$1" | GH_TASKS_WANT="$3" awk -F'\t' -v fid="$2" '
    BEGIN { want = tolower(ENVIRON["GH_TASKS_WANT"] "") }
    $1 == "OPTION" && $2 == fid {
      name = $4; for (i = 5; i <= NF; i++) name = name "\t" $i
      if (tolower(name) == want) { print name; exit }
    }')"
  [[ -n "$hit" ]] || return 1
  printf '%s' "$hit"
}

# Prints the request body that adds option $3, coloured $4 and described $5, to
# field $1: every OPTJSON line for that field in $2, unchanged and in order, then
# the new option. The body goes to gh_tasks_api --input, since a list of objects
# cannot travel as -f variables.
gh_tasks_option_body() {
  local fid="$1" lines="$2" name="$3" color="$4" desc="$5" opts
  opts="$(printf '%s\n' "$lines" | awk -F'\t' -v fid="$fid" '
    $1 == "OPTJSON" && $2 == fid {
      o = $4; for (i = 5; i <= NF; i++) o = o "\t" $i
      printf "%s, ", o
    }')"
  printf '{"query": %s, "variables": {"f": %s, "o": [%s{"name": %s, "color": %s, "description": %s}]}}' \
    "$(gh_tasks_json_string "$GH_TASKS_ADD_OPTION_MUTATION")" "$(gh_tasks_json_string "$fid")" \
    "$opts" "$(gh_tasks_json_string "$name")" "$(gh_tasks_json_string "$color")" \
    "$(gh_tasks_json_string "$desc")"
}

# Compares field $1's options before ($2) and after ($3) a change. Prints LOST,
# RENAMED then RENAMEDTO, or CHANGED (same name, another colour or description)
# for an existing option that did not come back as it was, NEW for each option
# that appeared, and NONEW when none did; returns 1 for any of those but NEW.
# Each line is the tag, the option's id and one name, so a name holding a tab
# is the rest of its line.
gh_tasks_option_check() {
  { printf '%s\n' "$2" | awk '{ print "B\t" $0 }'
    printf '%s\n' "$3" | awk '{ print "A\t" $0 }'; } | awk -F'\t' -v fid="$1" '
    $2 == "OPTION" && $3 == fid {
      # "" keeps every name text: awk compares number-like strings as numbers,
      # and 1.1 renamed to 1.10 must not read as unchanged.
      id = $4 ""; name = $5 ""; for (i = 6; i <= NF; i++) name = name "\t" $i
      if ($1 == "B") { before[id] = name; bo[++nb] = id }
      else           { after[id] = name; ao[++na] = id }
    }
    $2 == "OPTJSON" && $3 == fid {
      id = $4 ""; o = $5 ""; for (i = 6; i <= NF; i++) o = o "\t" $i
      if ($1 == "B") bj[id] = o; else aj[id] = o
    }
    END {
      bad = 0
      for (i = 1; i <= nb; i++) {
        id = bo[i]
        if (!(id in after))             { print "LOST\t" id "\t" before[id]; bad = 1 }
        else if (after[id] != before[id]) { print "RENAMED\t" id "\t" before[id]; print "RENAMEDTO\t" id "\t" after[id]; bad = 1 }
        else if ((id in bj) && (id in aj) && aj[id] != bj[id]) { print "CHANGED\t" id "\t" before[id]; bad = 1 }
      }
      for (i = 1; i <= na; i++) if (!(ao[i] in before)) { print "NEW\t" ao[i] "\t" after[ao[i]]; nn++ }
      if (nn == 0) { print "NONEW"; bad = 1 }
      exit bad
    }'
}

# Picks the option this run added from gh_tasks_option_check's output $1: the new
# one named $2 exactly, else ignoring case, else, when $3 is "loose", the first
# new one. Prints it as OURS and every other new option as OTHER.
gh_tasks_option_ours() {
  printf '%s\n' "$1" | GH_TASKS_WANT="$2" awk -F'\t' -v loose="${3:-}" '
    BEGIN { want = ENVIRON["GH_TASKS_WANT"] "" }
    $1 == "NEW" { n++; name[n] = $3 ""; for (i = 4; i <= NF; i++) name[n] = name[n] "\t" $i }
    END {
      for (i = 1; i <= n && !ours; i++) if (name[i] == want) ours = i
      for (i = 1; i <= n && !ours; i++) if (tolower(name[i]) == tolower(want)) ours = i
      if (!ours && loose == "loose" && n > 0) ours = 1
      if (ours) print "OURS\t" name[ours]
      for (i = 1; i <= n; i++) if (i != ours) print "OTHER\t" name[i]
    }'
}
