#!/usr/bin/env bash
# Submit a reviewed draft to thatfixedit.info, or check the API key.
#
#   submit.sh --check         show the account and its default status (draft/published)
#   submit.sh <draft.json>    POST the draft; the response is saved as <draft>.response.json
#
# The key comes from $THATFIXEDIT_API_KEY, or ~/.config/thatfixedit/token.
# It is passed to curl on stdin so it never shows up in the process list.
set -euo pipefail

API="${THATFIXEDIT_API_URL:-https://thatfixedit.info/api}"
TOKEN_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/thatfixedit/token"
USER_AGENT="ThatFixedItSkill/1.0 (+https://github.com/tbeebe/ThatFixedItSkill)"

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
    msg=$(cat "$body")
  [[ -n $msg ]] && echo "$msg" >&2
  case $code in
    401) echo "hint: the key is missing, invalid or was reissued; update it." >&2 ;;
    429) echo "hint: too many failed key attempts from this IP; wait 15 minutes." >&2 ;;
    403) echo "hint: if the body mentions error 1010, Cloudflare blocked the client signature, not the site." >&2 ;;
  esac
}

if [[ ${1:-} == --check ]]; then
  body=$(mktemp)
  trap 'rm -f "$body"' EXIT
  code=$(api GET /me "$body")
  if [[ $code != 2* ]]; then show_error "$code" "$body"; exit 1; fi
  jq . "$body"
  exit 0
fi

draft=${1:?usage: submit.sh --check | submit.sh <draft.json>}
[[ -r $draft ]] || { echo "error: cannot read $draft" >&2; exit 2; }

# Catch the obvious 422s before sending anything.
problems=$(jq -r '
  [ (if (.title // "" | length) == 0 then "title is missing" else empty end),
    (if (.title // "" | length) > 200 then "title is over 200 characters" else empty end),
    (if (.summary // "" | length) == 0 then "summary is missing" else empty end),
    (if (.messages // [] | map(.role) | index("user")) == null then "messages needs a user message" else empty end),
    (if (.messages // [] | map(.role) | index("assistant")) == null then "messages needs an assistant message" else empty end),
    (if (.messages // [])[0].role != "user" then "the first message should be from the user" else empty end),
    (if (.tags // [] | if type == "array" then length else 0 end) > 10 then "more than 10 tags" else empty end)
  ] | .[]' "$draft") || { echo "error: $draft is not valid JSON" >&2; exit 2; }
if [[ -n $problems ]]; then
  echo "error: draft is not ready:" >&2
  sed 's/^/  - /' <<< "$problems" >&2
  exit 2
fi

resp="${draft%.json}.response.json"
code=$(api POST /fixes "$resp" -H 'Content-Type: application/json' --data-binary "@$draft")
if [[ $code != 2* ]]; then show_error "$code" "$resp"; exit 1; fi

jq -r '
  "status:  \(.status)",
  "url:     \(.url)",
  "edit:    \(.edit_url)",
  (if .draft_reason then "why draft: \(.draft_reason)" else empty end),
  (if (.warnings // []) | length > 0
     then "warnings:", (.warnings[] | "  - \(if type == "string" then . else tojson end)")
     else empty end)' "$resp"
echo "saved:   $resp"
