#!/usr/bin/env bash
# Talk to the thatfixedit.info API.
#
#   submit.sh --check                  show the account, its default status and unread messages
#   submit.sh <draft.json>             POST a new fix; the response is saved as <draft>.response.json
#   submit.sh --update <id> <draft>    replace title/summary/tags/ai_used/messages of fix <id> (keeps its status)
#   submit.sh --list [n]               your n most recently changed fixes (default 10)
#   submit.sh --messages [n]           your n newest messages from the site's admins (default 10)
#   submit.sh --mark-read <id>         mark messages up to and including <id> as read
#
# New fixes are sent with an Idempotency-Key derived from the draft's contents, so
# re-running the same unchanged draft (e.g. after a timeout) can't create a duplicate.
#
# The key comes from $THATFIXEDIT_API_KEY, or ~/.config/thatfixedit/token.
# It is passed to curl on stdin so it never shows up in the process list.
set -euo pipefail

API="${THATFIXEDIT_API_URL:-https://thatfixedit.info/api}"
TOKEN_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/thatfixedit/token"
USER_AGENT="ThatFixedItSkill/1.2 (+https://github.com/tbeebe/ThatFixedItSkill)"

key="${THATFIXEDIT_API_KEY:-}"
if [[ -z $key && -r $TOKEN_FILE ]]; then
  key=$(tr -d '[:space:]' < "$TOKEN_FILE")
fi
if [[ -z $key ]]; then
  echo "error: no API key. Create one at https://thatfixedit.info/account, then put it in" >&2
  echo "       $TOKEN_FILE (chmod 600) or export THATFIXEDIT_API_KEY." >&2
  exit 2
fi

# api METHOD PATH OUTFILE [extra curl args...]  -> prints the HTTP status code
api() {
  local method=$1 path=$2 out=$3
  shift 3
  printf 'header = "Authorization: Bearer %s"\n' "$key" |
    curl -sS -K - -X "$method" -o "$out" -w '%{http_code}' \
      -A "$USER_AGENT" -H 'Accept: application/json' "$@" "$API$path"
}

show_error() {
  local code=$1 body=$2
  echo "error: HTTP $code" >&2
  local msg
  msg=$(jq -r '.error // empty, (.errors // [] | .[] | "  - \(if type == "string" then . else tojson end)")' "$body" 2>/dev/null) ||
    msg=$(head -c 500 "$body")
  [[ -n $msg ]] && echo "$msg" >&2
  case $code in
    401) echo "hint: the key is missing, invalid or was reissued; update it." >&2 ;;
    403) echo "hint: if the body mentions error 1010, Cloudflare blocked the client signature, not the site." >&2 ;;
    404) echo "hint: no fix with that ID belongs to this account." >&2 ;;
    409) if jq -e '.code == "request_in_progress"' "$body" >/dev/null 2>&1; then
           echo "hint: the first attempt is still being processed; wait a moment and run the same command again." >&2
         else
           echo "hint: the fix was changed (probably on the site) since it was read; re-read it and redo the change." >&2
         fi ;;
    413) echo "hint: the request is over 3 MB; trim long output or files." >&2 ;;
    422) if jq -e '.code == "blocked_content"' "$body" >/dev/null 2>&1; then
           echo "hint: the hate-speech filter refused it. Remove or redact the listed words; do not retry unchanged." >&2
         elif jq -e '.code == "idempotency_key_reused"' "$body" >/dev/null 2>&1; then
           echo "hint: the idempotency key was reused with a different body; this should not happen, report it." >&2
         fi ;;
    429) echo "hint: too many failed key attempts from this IP; wait 15 minutes." >&2 ;;
    5*)  echo "hint: re-running the same UNCHANGED draft is safe (same idempotency key, no duplicate)." >&2
         echo "      If you change the draft first, run --list to check it wasn't saved." >&2 ;;
  esac
}

# Print the result of a POST or PATCH.
show_result() {
  jq -r '
    (if .action then "action:  \(.action)" else empty end),
    "status:  \(.status)",
    "url:     \(.url)",
    "edit:    \(.edit_url)",
    (if .draft_reason then "why draft: \(.draft_reason)" else empty end),
    (if .held_for_review then "HELD FOR REVIEW: an admin must approve it; the answer arrives in --messages." else empty end),
    (if (.warnings // []) | length > 0
       then "warnings:", (.warnings[] | "  - \(if type == "string" then . else tojson end)")
       else empty end)' "$1"
}

# Catch the obvious 422s before sending anything.
check_draft() {
  local draft=$1 problems
  [[ -r $draft ]] || { echo "error: cannot read $draft" >&2; exit 2; }
  problems=$(jq -r '
    [ (if (.title // "" | length) == 0 then "title is missing" else empty end),
      (if (.title // "" | length) > 200 then "title is over 200 characters" else empty end),
      (if (.summary // "" | length) == 0 then "summary is missing" else empty end),
      (if (.summary // "" | utf8bytelength) > 60000 then "summary is over 60,000 bytes" else empty end),
      (if ([.messages // [] | .[] | .content // "" | utf8bytelength] | add // 0) > 2000000
         then "messages add up to over 2,000,000 bytes" else empty end),
      (if (.messages // [] | map(.role) | index("user")) == null then "messages needs a user message" else empty end),
      (if (.messages // [] | map(.role) | index("assistant")) == null then "messages needs an assistant message" else empty end),
      (if (.messages // [])[0].role != "user" then "the first message should be from the user" else empty end),
      (if (.ai_used // "" | length) > 60 then "ai_used is over 60 characters" else empty end),
      (if (.tags // [] | if type == "array" then length else 0 end) > 10 then "more than 10 tags" else empty end),
      (.tags // [] | if type == "array" then .[] else empty end | select(length > 50) | "tag over 50 characters: \(.)")
    ] | .[]' "$draft") || { echo "error: $draft is not valid JSON" >&2; exit 2; }
  if [[ -n $problems ]]; then
    echo "error: draft is not ready:" >&2
    sed 's/^/  - /' <<< "$problems" >&2
    exit 2
  fi
  if (( $(wc -c < "$draft") > 3000000 )); then
    echo "error: draft is over the 3 MB request limit; trim long output or files." >&2
    exit 2
  fi
}

body=$(mktemp)
trap 'rm -f "$body" "$body.patch" "$body.hdr"' EXIT

case ${1:-} in
  --check)
    code=$(api GET /me "$body")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq . "$body"
    ;;

  --list)
    n=${2:-10}
    code=$(api GET "/fixes?limit=$n" "$body")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq -r '.fixes[] | "\(.id)\t\(.status)\t\(.updated_at[0:16])\t\(.title)\n\t\(.url)"' "$body"
    ;;

  --messages)
    n=${2:-10}
    code=$(api GET "/messages?limit=$n" "$body")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq -r '"unread: \(.unread)",
      (.messages[] | "",
        "#\(.id) [\(.created_at[0:16])] \(.kind | ascii_upcase)\(if .read then "" else " (unread)" end): \(.subject)",
        .body,
        (if .note then "Admin note: \(.note)" else empty end),
        (if .fix_url then .fix_url else empty end))' "$body"
    ;;

  --mark-read)
    up_to=${2:?usage: submit.sh --mark-read <id>}
    [[ $up_to =~ ^[0-9]+$ ]] || { echo "error: message id must be a number" >&2; exit 2; }
    code=$(api POST /messages/read "$body" -H 'Content-Type: application/json' --data "{\"up_to_id\": $up_to}")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq -r '"marked read: \(.marked), still unread: \(.unread)"' "$body"
    ;;

  --update)
    id=${2:?usage: submit.sh --update <id> <draft.json>}
    draft=${3:?usage: submit.sh --update <id> <draft.json>}
    [[ $id =~ ^[0-9]+$ ]] || { echo "error: fix id must be a number" >&2; exit 2; }
    check_draft "$draft"
    # Read the current version so edits made on the site since then are not overwritten.
    code=$(api GET "/fixes/$id" "$body")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    echo "updating: $(jq -r '.title' "$body") ($(jq -r '.status' "$body"))"
    # Status is left out on purpose: the fix keeps whatever status it has.
    jq --arg v "$(jq -r '.version' "$body")" \
      '{title, summary, tags, ai_used, messages} | with_entries(select(.value != null)) + {if_version: $v}' \
      "$draft" > "$body.patch"
    resp="${draft%.json}.update-response.json"
    code=$(api PATCH "/fixes/$id" "$resp" -H 'Content-Type: application/json' --data-binary "@$body.patch")
    [[ $code == 2* ]] || { show_error "$code" "$resp"; exit 1; }
    show_result "$resp"
    echo "saved:   $resp"
    ;;

  ""|-*)
    sed -n '2,12s/^# \{0,1\}//p' "$0" >&2
    exit 2
    ;;

  *)
    draft=$1
    check_draft "$draft"
    resp="${draft%.json}.response.json"
    idem="tfi-skill-$(sha256sum "$draft" | cut -c1-64)"
    code=$(api POST /fixes "$resp" -D "$body.hdr" -H 'Content-Type: application/json' \
      -H "Idempotency-Key: $idem" --data-binary "@$draft")
    [[ $code == 2* ]] || { show_error "$code" "$resp"; exit 1; }
    if grep -qi '^idempotent-replayed: *true' "$body.hdr"; then
      echo "note:    this draft was already submitted; showing the original result (no duplicate made)."
    fi
    show_result "$resp"
    echo "saved:   $resp"
    ;;
esac
