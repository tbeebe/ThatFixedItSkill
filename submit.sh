#!/usr/bin/env bash
# Talk to the API of a ThatFixedIt server you choose (your own install, or the public thatfixedit.info).
#
# Setup
#   submit.sh --connect --url <server> [name]   connect this machine to a server: prints a link and code to approve
#   submit.sh --connect-wait            wait for the approval, save the key and make that server the default
#   submit.sh --site [url]              show which server is used (and whether there's a key for it), or switch
#   submit.sh --check                   show the account, its default status and unread messages
#
# Before writing (no key needed on a public server)
#   submit.sh --search "<words>" [n]    search published fixes for an existing answer
#   submit.sh --show <id>               one published fix: summary, worked count, comments
#
# Your fixes
#   submit.sh <draft.json>              POST a new fix (chat, script or article); response saved as <draft>.response.json
#   submit.sh --update <id> <draft>     change fix <id> to match the fields in <draft> (keeps its status)
#   submit.sh --list [n]                your n most recently changed fixes (default 10)
#   submit.sh --messages [n]            your n newest messages (admin decisions, comments; default 10)
#   submit.sh --mark-read <id>          mark messages up to and including <id> as read
#
# Other people's fixes
#   submit.sh --worked <id> [note]      say a published fix worked for you (note: where you tried it)
#   submit.sh --unworked <id>           take that back
#   submit.sh --comment <id> <file.md> [--ack-sensitive]   comment on a published fix
#
# Which server: --url <server> on any command, else $THATFIXEDIT_URL, else the one saved by
# --connect-wait or --site (~/.config/thatfixedit/url). There is no default: with none of those,
# every command stops without contacting anything (--connect asks for the address if run in a terminal).
# Servers must be https://, except http://localhost, 127.0.0.1 and [::1]. Other plain-http
# servers need THATFIXEDIT_ALLOW_HTTP=1, because the key then crosses the network unencrypted.
#
# Each server has its own key file, ~/.config/thatfixedit/token-<host>, so a key is only ever sent
# to the server that issued it. $THATFIXEDIT_API_KEY or $THATFIXEDIT_TOKEN_FILE override that.
# The key is passed to curl on stdin so it never shows up in the process list, and never printed.
#
# New fixes are sent with an Idempotency-Key derived from the draft's contents, so
# re-running the same unchanged draft (e.g. after a timeout) can't create a duplicate.
set -euo pipefail

# There is deliberately no default server: nothing is contacted until the user names one.
# Only keys saved by versions before per-server files are tied to this address (see set_site).
LEGACY_URL="https://thatfixedit.info"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/thatfixedit"
URL_FILE="$CONF_DIR/url"
USER_AGENT="ThatFixedItSkill/1.4 (+https://github.com/tbeebe/ThatFixedItSkill)"

# Pull "--url <server>" out of the arguments, wherever it is.
url_arg=""
args=()
while (( $# )); do
  if [[ $1 == --url ]]; then
    url_arg=${2:?usage: --url <server, e.g. https://fixes.example.com>}
    shift 2
  else
    args+=("$1")
    shift
  fi
done
set -- "${args[@]+"${args[@]}"}"

# normalize_url URL: drop trailing slashes and a trailing /api; refuse what isn't a plain server address.
normalize_url() {
  local u=$1
  [[ $u =~ ^[A-Za-z][A-Za-z0-9+.-]*:// ]] || u="https://$u"
  u="$(printf %s "${u%%://*}" | tr '[:upper:]' '[:lower:]')://${u#*://}"
  u=${u%/}; u=${u%/api}; u=${u%/}
  if [[ ! $u =~ ^(https?)://([A-Za-z0-9.-]+|\[[0-9A-Fa-f:]+\])(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$ ]]; then
    echo "error: '$1' doesn't look like a server address (e.g. https://fixes.example.com)." >&2
    return 2
  fi
  local scheme=${BASH_REMATCH[1]} host=${BASH_REMATCH[2]}
  if [[ $scheme == http ]]; then
    case $(printf %s "$host" | tr "[:upper:]" "[:lower:]") in
      localhost|127.0.0.1|\[::1\]) ;;
      *) if [[ ${THATFIXEDIT_ALLOW_HTTP:-} != 1 ]]; then
           echo "error: $u is plain http://, so the key would cross the network unencrypted." >&2
           echo "       Use https:// (recommended), or set THATFIXEDIT_ALLOW_HTTP=1 if you accept that risk." >&2
           return 2
         fi
         echo "warning: $u is plain http://; the key is sent unencrypted (THATFIXEDIT_ALLOW_HTTP=1)." >&2 ;;
    esac
  fi
  printf '%s\n' "$u"
}

# host_id URL: the host (and port) as a file-name-safe string, e.g. fixes.example.com or localhost_8080.
host_id() {
  local h=${1#*://}
  h=${h%%/*}
  h=$(printf %s "$h" | tr "[:upper:]" "[:lower:]")
  printf '%s\n' "${h//[^a-z0-9.-]/_}"
}

# set_site URL FROM: use URL as the server and pick its key file.
set_site() {
  BASE=$1; SITE_FROM=$2; API="$BASE/api"
  if [[ -n ${THATFIXEDIT_TOKEN_FILE:-} ]]; then
    TOKEN_FILE=$THATFIXEDIT_TOKEN_FILE
  else
    TOKEN_FILE="$CONF_DIR/token-$(host_id "$BASE")"
    # Keys saved before per-server files existed were always for thatfixedit.info.
    if [[ $BASE == "$LEGACY_URL" && ! -e $TOKEN_FILE && -e $CONF_DIR/token ]]; then
      TOKEN_FILE="$CONF_DIR/token"
    fi
  fi
}

# need_site: stop unless a server has been named (by --url, THATFIXEDIT_URL or a saved setting).
need_site() {
  [[ -n $BASE ]] && return 0
  echo "error: no ThatFixedIt server is set, so nothing was contacted." >&2
  echo "       Connect to your server first:  submit.sh --connect --url https://<your server>" >&2
  echo "       (or pass --url <server> on this command, or set THATFIXEDIT_URL)." >&2
  if [[ -e $CONF_DIR/token ]]; then
    echo "       $CONF_DIR/token is a key from an earlier version, issued by $LEGACY_URL." >&2
    echo "       To keep using that server, run:  submit.sh --site $LEGACY_URL" >&2
  fi
  exit 2
}

BASE=""; SITE_FROM="not set"; API=""; TOKEN_FILE=""
if [[ -n $url_arg ]]; then
  set_site "$(normalize_url "$url_arg")" "--url"
elif [[ -n ${THATFIXEDIT_URL:-} ]]; then
  set_site "$(normalize_url "$THATFIXEDIT_URL")" "THATFIXEDIT_URL"
elif [[ -r $URL_FILE && -s $URL_FILE ]]; then
  set_site "$(normalize_url "$(tr -d '[:space:]' < "$URL_FILE")")" "saved in $URL_FILE"
fi
if [[ -n ${THATFIXEDIT_TOKEN_FILE:-} ]]; then
  PENDING_FILE="$THATFIXEDIT_TOKEN_FILE.connect-pending.json"
else
  PENDING_FILE="$CONF_DIR/connect-pending.json"
fi

key=""
load_key() {
  key="${THATFIXEDIT_API_KEY:-}"
  if [[ -z $key && -r $TOKEN_FILE ]]; then
    key=$(tr -d '[:space:]' < "$TOKEN_FILE")
  fi
  if [[ -z $key ]]; then
    echo "error: no API key for $BASE ($SITE_FROM)." >&2
    echo "       Run: submit.sh --connect --url <your server>   (or create a key at $BASE/account" >&2
    echo "       and put it in $TOKEN_FILE with chmod 600, or export THATFIXEDIT_API_KEY)." >&2
    exit 2
  fi
}

# api METHOD PATH OUTFILE [extra curl args...]  -> prints the HTTP status code (sends the key)
api() {
  local method=$1 path=$2 out=$3
  shift 3
  printf 'header = "Authorization: Bearer %s"\n' "$key" |
    curl -sS -K - -X "$method" -o "$out" -w '%{http_code}' \
      -A "$USER_AGENT" -H 'Accept: application/json' "$@" "$API$path" || true
}

# pub METHOD PATH OUTFILE [extra curl args...]  -> same, without the key (public and connect endpoints)
pub() {
  local method=$1 path=$2 out=$3
  shift 3
  curl -sS -X "$method" -o "$out" -w '%{http_code}' \
    -A "$USER_AGENT" -H 'Accept: application/json' "$@" "$API$path" || true
}

# public_get PATH OUTFILE: read a public endpoint without the key; on a members-only
# site (401) retry with the key if one is configured.
public_get() {
  local code
  code=$(pub GET "$1" "$2")
  if [[ $code == 401 ]]; then
    key="${THATFIXEDIT_API_KEY:-}"
    [[ -z $key && -r $TOKEN_FILE ]] && key=$(tr -d '[:space:]' < "$TOKEN_FILE")
    [[ -n $key ]] && code=$(api GET "$1" "$2")
  fi
  echo "$code"
}

json_code() { jq -r '.code // empty' "$1" 2>/dev/null || true; }

show_error() {
  local code=$1 body=$2 c
  c=$(json_code "$body")
  echo "error: HTTP $code" >&2
  local msg
  msg=$(jq -r '.error // empty, (.errors // [] | .[] | "  - \(if type == "string" then . else tojson end)"),
               (.warnings // [] | if length > 0 then "warnings:", (.[] | "  - \(.)") else empty end)' "$body" 2>/dev/null) ||
    msg=$(head -c 500 "$body")
  [[ -n $msg ]] && echo "$msg" >&2
  case $code in
    000) echo "hint: could not reach $BASE. Check the address (submit.sh --site) and that the server is running." >&2 ;;
    401) echo "hint: the key is missing, invalid or was revoked. Run --connect, or create a new key on the Account page." >&2 ;;
    403) if [[ $c == https_required ]]; then
           echo "hint: the request went over plain HTTP. Revoke that key on the Account page and create a new one." >&2
         else
           echo "hint: if the body mentions error 1010, Cloudflare blocked the client signature, not the site." >&2
         fi ;;
    404) echo "hint: no such fix (or it isn't yours / isn't published)." >&2 ;;
    409) case $c in
           request_in_progress) echo "hint: the first attempt is still being processed; wait a moment and run the same command again." >&2 ;;
           too_many_keys) echo "hint: the account already has 20 keys; revoke one on the Account page, then --connect again." >&2 ;;
           *) echo "hint: the fix was changed (probably on the site) since it was read; re-read it and redo the change." >&2 ;;
         esac ;;
    413) echo "hint: the request is over 3 MB; trim long output or files." >&2 ;;
    422) case $c in
           blocked_content) echo "hint: the hate-speech filter refused it. Remove or redact the listed words; do not retry unchanged." >&2 ;;
           idempotency_key_reused) echo "hint: the idempotency key was reused with a different body; this should not happen, report it." >&2 ;;
         esac ;;
    429) if [[ $c == rate_limited ]]; then
           echo "hint: public API rate limit (60/minute); wait a minute." >&2
         else
           echo "hint: too many failed key attempts from this IP; wait 15 minutes." >&2
         fi ;;
    5*)  echo "hint: re-running the same UNCHANGED draft is safe (same idempotency key, no duplicate)." >&2
         echo "      If you change the draft first, run --list to check it wasn't saved." >&2 ;;
  esac
}

# Print the result of a POST or PATCH.
show_result() {
  jq -r '
    (if .action then "action:  \(.action)" else empty end),
    "status:  \(.status)",
    (if .kind then "kind:    \(.kind)" else empty end),
    "url:     \(.url)",
    "edit:    \(.edit_url)",
    (if .draft_reason then "why draft: \(.draft_reason)" else empty end),
    (if .held_for_review then "HELD FOR REVIEW: an admin must approve it; the answer arrives in --messages." else empty end),
    (if (.warnings // []) | length > 0
       then "warnings:", (.warnings[] | "  - \(if type == "string" then . else tojson end)")
       else empty end)' "$1"
}

# check_draft FILE new|patch: catch the obvious 422s before sending anything.
# "new" also checks that the fields the entry's kind needs are there; "patch" only checks what is present.
check_draft() {
  local draft=$1 mode=$2 problems
  [[ -r $draft ]] || { echo "error: cannot read $draft" >&2; exit 2; }
  problems=$(jq -r --arg mode "$mode" '
    (.kind // (if .script then "script" elif .article then "article" else "chat" end)) as $kind
    | [ (if ($kind | IN("chat", "script", "article")) | not then "kind must be chat, script or article" else empty end),
        (if $mode == "new" then
          (if (.title // "" | length) == 0 then "title is missing" else empty end),
          (if (.summary // "" | length) == 0 then "summary is missing" else empty end),
          (if $kind == "chat" then
            (if (.messages // [] | map(.role) | index("user")) == null then "messages needs a user message" else empty end),
            (if (.messages // [] | map(.role) | index("assistant")) == null then "messages needs an assistant message" else empty end),
            (if (.messages // [])[0].role != "user" then "the first message should be from the user" else empty end)
           elif $kind == "script" then
            (if (.script.code // "" | length) == 0 then "script.code is missing" else empty end)
           elif $kind == "article" then
            (if (.article // "" | length) == 0 then "article is missing" else empty end)
           else empty end)
         else empty end),
        (if (.title // "" | length) > 200 then "title is over 200 characters" else empty end),
        (if (.summary // "" | utf8bytelength) > 60000 then "summary is over 60,000 bytes" else empty end),
        (if ([.messages // [] | .[] | .content // "" | utf8bytelength] | add // 0) > 2000000
           then "messages add up to over 2,000,000 bytes" else empty end),
        (if (.script.code // "" | utf8bytelength) > 1000000 then "script.code is over 1,000,000 bytes" else empty end),
        (if (.article // "" | utf8bytelength) > 1000000 then "article is over 1,000,000 bytes" else empty end),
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

need_id() { [[ ${1:-} =~ ^[0-9]+$ ]] || { echo "error: $2 must be a number" >&2; exit 2; }; }

body=$(mktemp)
trap 'rm -f "$body" "$body.patch" "$body.hdr"' EXIT

case ${1:-} in
  --connect|--connect-wait|--site|"") ;;
  -*) [[ $1 =~ ^--(search|show|check|list|messages|mark-read|worked|unworked|comment|update)$ ]] && need_site ;;
  *) need_site ;;
esac

case ${1:-} in
  --connect)
    if [[ -z $BASE ]]; then
      if [[ -t 0 && -t 2 ]]; then
        read -rp "Address of your ThatFixedIt server (e.g. https://fixes.example.com): " answer
        [[ -n $answer ]] || { echo "No server given; nothing was contacted." >&2; exit 2; }
        set_site "$(normalize_url "$answer")" "typed in"
      else
        echo "error: say which ThatFixedIt server to connect to; nothing was contacted." >&2
        echo "       Run: submit.sh --connect --url https://<your server> [name]" >&2
        echo >&2
        echo 'NOTE FOR AI ASSISTANTS (Claude Code and others) running this for a user:' >&2
        echo '  Do not choose a server address yourself. Ask the user which ThatFixedIt server to connect to, e.g.' >&2
        echo '  "What is the address of the ThatFixedIt server you want to connect to?", and wait for their answer.' >&2
        echo '  Do not suggest, assume or default to thatfixedit.info, or reuse an address from earlier in the conversation,' >&2
        echo '  unless the user types it in reply to that question. Then run this again with the address they gave.' >&2
        exit 2
      fi
    fi
    name=${2:-"Claude Code skill ($(hostname -s 2>/dev/null || hostname 2>/dev/null || echo this machine))"}
    echo "server: $BASE ($SITE_FROM)"
    code=$(pub POST /connect "$body" -H 'Content-Type: application/json' \
      --data "$(jq -n --arg n "$name" '{client_name: $n}')")
    if [[ $code != 2* ]] || ! jq -e '.device_code' "$body" >/dev/null 2>&1; then
      [[ $code == 000 ]] && echo "error: could not reach $BASE. Check the address and that the server is running." >&2
      [[ $code == 2* ]] && echo "error: $BASE answered, but not like a ThatFixedIt server. Check the address." >&2
      [[ $code != 2* && $code != 000 ]] && show_error "$code" "$body"
      exit 1
    fi
    mkdir -p "$(dirname "$PENDING_FILE")" "$(dirname "$TOKEN_FILE")"
    (umask 077; jq --argjson now "$(date +%s)" --arg url "$BASE" --arg tf "$TOKEN_FILE" \
      '{device_code, interval, expires_at: ($now + .expires_in), url: $url, token_file: $tf}' "$body" > "$PENDING_FILE")
    jq -r '.message, "",
      "Approve here: \(.verification_url_complete)",
      "Code:         \(.user_code)   (expires in \(.expires_in / 60 | floor) minutes)", "",
      "Then run: submit.sh --connect-wait"' "$body"
    ;;

  --connect-wait)
    [[ -r $PENDING_FILE ]] || { echo "error: nothing to wait for; run --connect first." >&2; exit 2; }
    device=$(jq -r '.device_code' "$PENDING_FILE")
    interval=$(jq -r '.interval // 5' "$PENDING_FILE")
    expires=$(jq -r '.expires_at' "$PENDING_FILE")
    # Finish against the server --connect was started on, whatever is the default now.
    BASE=$(jq -r '.url // empty' "$PENDING_FILE"); API="$BASE/api"
    [[ -n $BASE ]] || { rm -f "$PENDING_FILE"; echo "error: the pending request doesn't say which server it was for. Run --connect again." >&2; exit 2; }
    TOKEN_FILE=$(jq -r --arg d "$TOKEN_FILE" '.token_file // $d' "$PENDING_FILE")
    echo "waiting for approval on $BASE ..."
    while (( $(date +%s) < expires )); do
      sleep "$interval"
      code=$(pub POST /connect/token "$body" -H 'Content-Type: application/json' \
        --data "$(jq -n --arg d "$device" '{device_code: $d}')")
      c=$(json_code "$body")
      if [[ $code == 2* ]]; then
        [[ -f $TOKEN_FILE ]] && cp -p "$TOKEN_FILE" "$TOKEN_FILE.old"
        (umask 077; jq -r '.api_key' "$body" > "$TOKEN_FILE")
        chmod 600 "$TOKEN_FILE"
        rm -f "$PENDING_FILE"
        (umask 077; printf '%s\n' "$BASE" > "$URL_FILE")
        jq -r '"Connected to '"$BASE"' as \(.display_name) (\(.username)). Key \"\(.key_name)\" saved to '"$TOKEN_FILE"'.",
               "API submissions are saved as: \(.default_status)"' "$body"
        echo "$BASE is now this machine's default server (saved in $URL_FILE)."
        [[ -f $TOKEN_FILE.old ]] && echo "The previous key was kept in $TOKEN_FILE.old; revoke it on the Account page if it's no longer used."
        [[ -n ${THATFIXEDIT_API_KEY:-} ]] && echo "note: THATFIXEDIT_API_KEY is set and takes precedence over the saved key; unset it to use the new one."
        [[ -n ${THATFIXEDIT_URL:-} && $(normalize_url "$THATFIXEDIT_URL") != "$BASE" ]] &&
          echo "note: THATFIXEDIT_URL is set to another server and takes precedence; unset it to use $BASE."
        exit 0
      fi
      case $c in
        authorization_pending) ;;
        slow_down) interval=$((interval + 5)) ;;
        access_denied) rm -f "$PENDING_FILE"; echo "The request was denied on the site. Nothing was saved." >&2; exit 1 ;;
        expired_token) rm -f "$PENDING_FILE"; echo "The code expired or was already used. Run --connect again." >&2; exit 1 ;;
        *) show_error "$code" "$body"; exit 1 ;;
      esac
    done
    rm -f "$PENDING_FILE"
    echo "The code expired before it was approved. Run --connect again." >&2
    exit 1
    ;;

  --site)
    if [[ -n ${2:-} ]]; then
      new=$(normalize_url "$2")
      mkdir -p "$CONF_DIR"
      (umask 077; printf '%s\n' "$new" > "$URL_FILE")
      set_site "$new" "saved in $URL_FILE"
      [[ -n ${THATFIXEDIT_URL:-} ]] && echo "note: THATFIXEDIT_URL is set and takes precedence over the saved server."
    fi
    if [[ -z $BASE ]]; then
      echo "server:   none set (nothing will be contacted until you choose one)"
      echo "          Run: submit.sh --connect --url https://<your server>"
      exit 0
    fi
    echo "server:   $BASE"
    echo "from:     $SITE_FROM"
    if [[ -n ${THATFIXEDIT_API_KEY:-} ]]; then
      echo "key:      from THATFIXEDIT_API_KEY"
    elif [[ -s $TOKEN_FILE ]]; then
      echo "key:      $TOKEN_FILE"
    else
      echo "key:      none yet. Run: submit.sh --connect --url $BASE"
    fi
    ;;

  --search)
    q=${2:?usage: submit.sh --search "<words>" [n]}
    n=${3:-5}
    code=$(public_get "/public/fixes?q=$(jq -rn --arg q "$q" '$q | @uri')&limit=$n" "$body")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq -r '"\(.total) match(es)",
      (.fixes[] | "",
        "#\(.id)  \(.title)",
        "    \(.kind), \(.ai_used // "AI"), by \(.author), worked for \(.worked_count // 0)\(if .superseded_by then ", REPLACED by #\(.superseded_by)" else "" end)",
        "    \(.url)",
        "    \(.summary | gsub("\\s+"; " ") | .[0:200])")' "$body"
    ;;

  --show)
    need_id "${2:-}" "fix id"
    code=$(public_get "/public/fixes/$2" "$body")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq -r '"#\(.id)  \(.title)",
      "\(.kind), \(.ai_used // "AI"), by \(.author), worked for \(.worked_count // 0), tags: \([.tags[]?.name] | join(", "))",
      "\(.url)", "", "Summary:", .summary,
      (if .superseded_by then "", "Replaced by #\(.superseded_by)" else empty end),
      (if (.comments // []) | length > 0 then "", "Comments:", (.comments[] | "- \(.author): \(.body)") else empty end)' "$body"
    ;;

  --check)
    load_key
    echo "server: $BASE ($SITE_FROM)"
    code=$(api GET /me "$body")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq . "$body"
    ;;

  --list)
    load_key
    n=${2:-10}
    code=$(api GET "/fixes?limit=$n" "$body")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq -r '.fixes[] | "\(.id)\t\(.status)\t\(.kind // "chat")\t\(.updated_at[0:16])\t\(.title)\n\t\(.url)"' "$body"
    ;;

  --messages)
    load_key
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
    load_key
    need_id "${2:-}" "message id"
    code=$(api POST /messages/read "$body" -H 'Content-Type: application/json' --data "{\"up_to_id\": $2}")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq -r '"marked read: \(.marked), still unread: \(.unread)"' "$body"
    ;;

  --worked)
    load_key
    need_id "${2:-}" "fix id"
    code=$(api POST "/fixes/$2/worked" "$body" -H 'Content-Type: application/json' \
      --data "$(jq -n --arg n "${3:-}" 'if $n == "" then {} else {note: $n} end')")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq -r '"Marked fix #\(.fix_id) as working for you. It has now worked for \(.worked_count)."' "$body"
    ;;

  --unworked)
    load_key
    need_id "${2:-}" "fix id"
    code=$(api DELETE "/fixes/$2/worked" "$body")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq -r '"Removed your confirmation from fix #\(.fix_id). Worked count: \(.worked_count)."' "$body"
    ;;

  --comment)
    load_key
    need_id "${2:-}" "fix id"
    file=${3:?usage: submit.sh --comment <id> <file.md> [--ack-sensitive]}
    [[ -r $file ]] || { echo "error: cannot read $file" >&2; exit 2; }
    ack=false; [[ ${4:-} == --ack-sensitive ]] && ack=true
    jq -n --rawfile b "$file" --argjson ack "$ack" '{body: $b} + (if $ack then {ack_sensitive: true} else {} end)' > "$body.patch"
    if (( $(jq -r '.body | length' "$body.patch") > 5000 )); then
      echo "error: comments are limited to 5,000 characters." >&2; exit 2
    fi
    code=$(api POST "/fixes/$2/comments" "$body" -H 'Content-Type: application/json' --data-binary "@$body.patch")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    jq -r '"Comment posted: \(.url // "(no url returned)")"' "$body"
    ;;

  --update)
    load_key
    need_id "${2:-}" "fix id"
    id=$2
    draft=${3:?usage: submit.sh --update <id> <draft.json>}
    check_draft "$draft" patch
    # Read the current version so edits made on the site since then are not overwritten.
    code=$(api GET "/fixes/$id" "$body")
    [[ $code == 2* ]] || { show_error "$code" "$body"; exit 1; }
    echo "updating: $(jq -r '.title' "$body") ($(jq -r '.status' "$body"))"
    # Only fields present in the draft are sent; status is never sent, so the fix keeps it.
    jq --arg v "$(jq -r '.version' "$body")" \
      'with_entries(select(.key | IN("title", "summary", "tags", "ai_used", "messages", "kind", "script", "article", "superseded_by")))
       + {if_version: $v}' "$draft" > "$body.patch"
    resp="${draft%.json}.update-response.json"
    code=$(api PATCH "/fixes/$id" "$resp" -H 'Content-Type: application/json' --data-binary "@$body.patch")
    [[ $code == 2* ]] || { show_error "$code" "$resp"; exit 1; }
    show_result "$resp"
    echo "saved:   $resp"
    ;;

  ""|-*)
    sed -n '2,/^set -e/{/^#/s/^# \{0,1\}//p;}' "$0" >&2
    exit 2
    ;;

  *)
    load_key
    draft=$1
    check_draft "$draft" new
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
