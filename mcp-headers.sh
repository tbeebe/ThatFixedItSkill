#!/usr/bin/env bash
# headersHelper for a ThatFixedIt server's MCP endpoint in Claude Code.
# Prints {"Authorization": "Bearer <key>"} from a key file (plain bash, no jq needed), so the key never has to be
# stored in Claude Code's config. Claude Code runs it on every connection and on a 401.
#
#   claude mcp add-json --scope user thatfixedit \
#     '{"type":"http","url":"https://<your server>/mcp","headersHelper":"~/.claude/skills/thatfixedit/mcp-headers.sh"}'
#
# Which server's key: the MCP server's URL if Claude Code passes it ($CLAUDE_CODE_MCP_SERVER_URL),
# else $THATFIXEDIT_URL, else the server saved by submit.sh (~/.config/thatfixedit/url). With none of those it
# sends no key at all (this script never contacts anything itself; Claude Code connects to the URL in its config).
# Key file: $THATFIXEDIT_TOKEN_FILE, else mcp-token-<host>, else token-<host> (both in ~/.config/thatfixedit).
# A key is only ever sent to the server it was saved for.
set -euo pipefail

dir="${XDG_CONFIG_HOME:-$HOME/.config}/thatfixedit"
url=${CLAUDE_CODE_MCP_SERVER_URL:-${THATFIXEDIT_URL:-}}
if [[ -z $url && -s $dir/url ]]; then
  url=$(tr -d '[:space:]' < "$dir/url")
fi
if [[ -z $url ]]; then
  echo '{}'
  echo "thatfixedit mcp-headers.sh: no server set, so no key was sent (run: submit.sh --connect --url <server>)" >&2
  exit 0
fi

# Same host id as submit.sh: host[:port], lower case, unsafe characters as _.
[[ $url == *://* ]] || url="https://$url"
host=${url#*://}
host=${host%%/*}
host=$(printf %s "$host" | tr "[:upper:]" "[:lower:]")
host=${host//[^a-z0-9.-]/_}

files=("${THATFIXEDIT_TOKEN_FILE:-}" "$dir/mcp-token-$host" "$dir/token-$host")
# Files saved before per-server keys existed were always for thatfixedit.info.
[[ $host == thatfixedit.info ]] && files+=("$dir/mcp-token" "$dir/token")

for f in "${files[@]}"; do
  if [[ -n $f && -r $f ]]; then
    key=$(tr -d '[:space:]' < "$f")
    # Keys are tfi_ plus hex, so they need no JSON escaping; refuse anything else.
    if [[ $key =~ ^[A-Za-z0-9_-]+$ ]]; then
      printf '{"Authorization":"Bearer %s"}\n' "$key"
      exit 0
    elif [[ -n $key ]]; then
      echo "thatfixedit mcp-headers.sh: $f does not look like an API key" >&2
    fi
  fi
done

# No key: send no auth header, so read-only tools still work on a public server.
echo '{}'
echo "thatfixedit mcp-headers.sh: no key for $host in $dir (run: submit.sh --connect --url <server>)" >&2
